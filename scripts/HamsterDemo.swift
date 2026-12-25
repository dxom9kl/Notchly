import AppKit
import ImageIO

/// Animate the actual Notchly raster over an off-screen SwiftUI Dock
/// fixture. The original screenshot stays entirely local and unchanged.
@main struct HamsterDemo {
    static func main() throws {
        guard CommandLine.arguments.count == 2,
              let source = CGImageSourceCreateWithURL(URL(fileURLWithPath:CommandLine.arguments[1]) as CFURL,nil),
              let still = CGImageSourceCreateImageAtIndex(source,0,nil) else { throw CocoaError(.fileReadUnknown) }
        let w = 960,h = 500
        let scale = CGFloat(still.width)/1840
        let rect = CGRect(x:378*scale,y:736*scale,width:480*scale,height:250*scale)
        guard let stage = still.cropping(to:rect),
              let c = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = c.data else { throw CocoaError(.fileReadCorruptFile) }
        c.scaleBy(x:2,y:2)
        let backdrop = CGRect(x:0,y:0,width:480,height:250)
        let baseline:CGFloat = 131
        for tick in 0..<240 {
            let time = Double(tick)/24
            let walking = time < 2.5 || time >= 7.5
            let x = 168+min(2.5,min(time,10-time))*43.2
            let sleeping = (5.5..<6.95).contains(time)
            let feeding = (2.5..<3.9).contains(time)
            let happy = (4.0..<5.0).contains(time)
            let pose = HamsterSprite.Pose(time:time,walking:walking,asleep:sleeping,curious:(6.95..<7.5).contains(time),
                gesture:feeding ? "treat":happy ? "pet":nil,outfit:.init(clothing:"coat",neck:"scarf",bed:"pillow",food:"apple"))
            c.interpolationQuality = .high
            c.draw(stage,in:backdrop)
            c.saveGState()
            c.translateBy(x:x,y:baseline)
            if time >= 7.5 { c.scaleBy(x:-1,y:1) }
            c.interpolationQuality = .none
            c.draw(HamsterSprite.frame(pose),in:.init(x:-27,y:0,width:54,height:54))
            c.restoreGState()
            if happy || sleeping {
                let span = happy ? time-4:(time-5.5)/1.45
                let symbol = happy ? ["0110110","1111111","1111111","0111110","0011100","0001000"]:
                    ["11111","00010","00100","01000","11111"]
                c.setFillColor(red:1,green:happy ? 0.38:0.96,blue:happy ? 0.58:0.93,alpha:min(1,(1-span)*5))
                for (row,line) in symbol.enumerated() {
                    for (col,bit) in line.enumerated() where bit == "1" {
                        c.fill(CGRect(x:x+18+CGFloat(col*2),y:baseline+52+span*17-CGFloat(row*2),width:2,height:2))
                    }
                }
            }
            FileHandle.standardOutput.write(Data(bytesNoCopy:bytes,count:w*h*4,deallocator:.none))
        }
    }
}
