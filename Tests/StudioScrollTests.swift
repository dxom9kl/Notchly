import Foundation
import CoreGraphics

@main
struct StudioScrollTests {
    static let rgb = CGColorSpace(name:CGColorSpace.sRGB)!
    static func frame(offset:Int,w:Int = 192,h:Int = 300,top:Int = 32,bottom:Int = 21,
                      sidebar:Int = 0,noise:Int = 0,seed:Int = 19,text:Bool = false) -> CGImage {
        let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                            space:rgb,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        let bytes = ctx.data!.assumingMemoryBound(to:UInt8.self)
        for y in 0..<h {
            for x in 0..<w {
                let i = (w*y+x)*4
                let yy = y+offset
                let value:Int
                if y < top { value = 52+(x%65) }
                else if y >= h-bottom { value = 36+(x%60) }
                else if x < sidebar { value = y < 128 && (y % 36) < 12 ? (x%31)+61:19 }
                else if text {
                    let line = yy/19
                    let maxX = w/2+(line*127+99)%(w/2)
                    let mark = ((x*73+yy*113+line*27) ^ (yy/8+line*751))%13
                    value = (yy%19 > 10 || x < 12 || x >= maxX || mark < 5) ? 245:32+mark
                } else {
                    var a = (yy+seed+7)&*16777619 ^ ((x/3)&*1072477)
                    a ^= a>>12;a = a&*130829;a ^= a>>9
                    value = 19+abs(a%209)
                }
                let v = min(255,value+(noise > 0 ? (x*y+noise)%4:0))
                bytes[i] = UInt8(v);bytes[i+1] = UInt8(v);bytes[i+2] = UInt8(v);bytes[i+3] = 255
            }
        }
        return ctx.makeImage()!
    }
    static func bytes(_ image:CGImage) -> Data {
        let ctx = CGContext(data:nil,width:image.width,height:image.height,bitsPerComponent:8,bytesPerRow:image.width*4,
                            space:rgb,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image,in:CGRect(x:0,y:0,width:image.width,height:image.height))
        return Data(bytes:ctx.data!,count:image.width*image.height*4)
    }
    static func main() throws {
        let first = frame(offset:0)
        let page = StudioScrollBook(first)!
        precondition(page.append(first) == .still)
        var offset = 0
        for step in [2,1,44,100,81,16,36,126,20,70,20] {
            offset += step
            let result = page.append(frame(offset:offset))
            precondition(result == .added(step),"\(result) wanted \(step)")
        }
        let result = page.image()!
        precondition(result.height == first.height+offset)
        let goal = frame(offset:0,h:300+offset)
        let a = bytes(result),b = bytes(goal)
        if a != b {
            let first = a.indices.first { a[$0] != b[$0] } ?? 0
            fatalError("unexpected seam at \(first/768) of \(result.height)")
        }
        precondition(page.append(frame(offset:offset-24)) == .backward)
        precondition(page.append(frame(offset:0,w:193)) == .miss)
        precondition(page.append(frame(offset:offset+401,seed:1357)) == .miss)
        precondition(page.append(frame(offset:offset+17,noise:2)) == .added(17))
        let fixed = StudioScrollBook(frame(offset:0,sidebar:52))!
        for i in 1...4 {
            precondition(fixed.append(frame(offset:i*50,sidebar:52)) == .added(50))
        }
        let sideData = bytes(fixed.image()!)
        for y in 32..<479 {
            let i = 4*(y*192+10)
            precondition(sideData[i] == (y < 128 && y%36 < 12 ? 71:19),"duplicate sidebar at \(y)")
        }
        let article = StudioScrollBook(frame(offset:0,text:true))!
        for i in 1...5 {
            let result = article.append(frame(offset:i*53,text:true))
            precondition(result == .added(53),"article \(result)")
        }
        let thumb = bytes(article.image(maxSide:100)!)
        precondition(thumb == bytes(article.image(maxSide:100)!))
        precondition(bytes(article.image()!) == bytes(frame(offset:0,h:565,text:true)))
        let cap = StudioScrollBook(first,maximum:310)!
        precondition(cap.append(frame(offset:29)) == .full)
        precondition(cap.image()!.height == 310)
        precondition(cap.image(maxSide:100)!.height == 100)
        precondition(cap.append(frame(offset:30)) == .full)
        let f = StudioScrollBook(frame(offset:0,h:640,top:0,bottom:0))!
        precondition(f.append(frame(offset:300,h:640,top:0,bottom:0)) == .added(300))
        print("StudioScrollTests passed: exact stitched pages, 1px and jump scroll, sticky edges, sidebar, noise, backtrack, mismatched and repeated frames, cap")
    }
}
