import SwiftUI

/// Original small, full-body pixel companion. Pose keys are quantized to
/// animation frames so several windows can share the same 36x36 raster.
struct HamsterSprite:View {
    struct Outfit:Hashable {
        var clothing:String?
        var neck:String?
        var hat:String?
        var bed:String?
        var food:String?
    }
    struct Pose:Hashable {
        var gait:Int
        var bob:Int
        var blink:Bool
        var twitch:Bool
        var pawLift:Int
        var curious:Bool
        var sleeping:Bool
        var gesture:String?
        var costume:Outfit
        var walking:Bool { gait >= 0 }

        init(time:TimeInterval,walking:Bool,asleep:Bool,curious:Bool,gesture:String?,outfit:Outfit) {
            let frame = time.isFinite ? Int(floor(abs(time.truncatingRemainder(dividingBy:3600))*12)):0
            self.curious = curious
            self.gesture = gesture
            costume = outfit
            sleeping = asleep
            let moving = walking && !asleep && !curious && gesture != "treat" && gesture != "pet"
            gait = moving ? frame%8 : -1
            blink = asleep || frame%53 == 38 || gesture == "pet"
            twitch = !asleep && (frame%41 == 16 || frame%41 == 17 || (curious && frame%7 < 2))
            // A small greeting on hover. Petting brings both paws up to the cheeks.
            // Keep this in the raster pose so the pointer mask follows each frame.
            if !asleep && gesture == "pet" {
                pawLift = [2,3,5,6,6,5,3,2][frame%8]
            } else if !asleep && curious && gesture == nil {
                let wave = [0,2,4,7,8,6,5,7,8,6,3,1]
                pawLift = frame%24 < wave.count ? wave[frame%24] : 0
            } else {
                pawLift = 0
            }
            if moving { bob = [0,1,2,1,0,1,2,1][frame%8] }
            else if gesture == "treat" { bob = frame%4 < 2 ? 1:0 }
            else if gesture == "play" { bob = [0,1,2,3,2,1][frame%6] }
            else { bob = frame%24 >= 12 ? 1:0 }
        }
    }

    let pose:Pose
    let side:CGFloat
    private static let atlas = SpriteAtlas()
    var body:some View {
        Image(decorative:Self.atlas.sample(pose).frame,scale:1)
            .interpolation(.none).resizable().frame(width:side,height:side)
            .accessibilityHidden(true)
    }
}

extension HamsterSprite {
    /// The status window is wider than the animal. Map AppKit coordinates to
    /// the actual pixel in the current costume, including direction and nap.
    struct Sample {
        let frame:CGImage
        let pixels:Data
        init(_ pose:Pose) {
            frame = HamsterSprite.frame(pose)
            pixels = frame.dataProvider!.data! as Data
        }
        func contains(_ point:CGPoint,in box:CGRect,mirrored:Bool) -> Bool {
            guard box.contains(point),box.width > 0,box.height > 0 else { return false }
            let left = min(edge-1,max(0,Int((point.x-box.minX)*CGFloat(edge)/box.width)))
            let y = min(edge-1,max(0,Int((box.maxY-point.y)*CGFloat(edge)/box.height)))
            let x = mirrored ? edge-1-left:left
            return pixels[(y*edge+x)*4+3] != 0
        }
    }
    @MainActor static func sample(_ pose:Pose) -> Sample { atlas.sample(pose) }
}

@MainActor
private final class SpriteAtlas {
    private var frames = [HamsterSprite.Pose:HamsterSprite.Sample]()
    func sample(_ pose:HamsterSprite.Pose) -> HamsterSprite.Sample {
        if let item = frames[pose] { return item }
        let item = HamsterSprite.Sample(pose)
        if frames.count >= 96 { frames.removeAll(keepingCapacity:true) }
        frames[pose] = item
        return item
    }
}

extension HamsterSprite {
    static let edge = 36
    static func frame(_ pose:Pose) -> CGImage {
        var grid = Pixels()
        grid.paint(pose)
        let bytes = Data(grid.bytes)
        let provider = CGDataProvider(data:bytes as CFData)!
        return CGImage(width:edge,height:edge,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:edge*4,
                       space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent)!
    }

    private struct Pixels {
        var bytes = [UInt8](repeating:0,count:edge*edge*4)
        let ink = 0x21192d, fur = 0x54475e, light = 0x79667a, shade = 0x372e46
        let pale = 0xfff0cf, milk = 0xfffae9, warm = 0xe9b698, pink = 0xf49199
        let copper = 0xb76463, gold = 0xffbf36, honey = 0xea7327, red = 0xf05862

        mutating func dot(_ x:Int,_ y:Int,_ value:Int) {
            guard x >= 0,y >= 0,x < edge,y < edge else { return }
            let i = (y*edge+x)*4
            bytes[i] = UInt8(truncatingIfNeeded:value >> 16)
            bytes[i+1] = UInt8(truncatingIfNeeded:value >> 8)
            bytes[i+2] = UInt8(truncatingIfNeeded:value)
            bytes[i+3] = 255
        }
        mutating func box(_ x:Int,_ y:Int,_ w:Int,_ h:Int,_ value:Int) {
            guard w > 0,h > 0 else { return }
            for row in y..<(y+h) { for col in x..<(x+w) { dot(col,row,value) } }
        }
        mutating func oval(_ x:Int,_ y:Int,_ w:Int,_ h:Int,_ value:Int) {
            for row in 0..<h {
                let b = (row*2+1-h)*w
                for col in 0..<w {
                    let a = (col*2+1-w)*h
                    if a*a+b*b <= w*w*h*h { dot(x+col,y+row,value) }
                }
            }
        }
        mutating func shape(_ x:Int,_ y:Int,_ w:Int,_ h:Int,_ value:Int) {
            oval(x-1,y-1,w+2,h+2,ink)
            oval(x,y,w,h,value)
        }
        mutating func paint(_ p:Pose) {
            let out = p.costume
            let nap = p.sleeping
            let walking = p.walking
            let dx = walking ? 2:(p.curious ? 1:0)
            let lift = p.bob
            let x = 17+dx
            let y = nap ? 21-lift:14-lift-(p.curious ? 1:0)
            let step = walking ? [0,2,3,2,0,-2,-3,-2][p.gait]:0
            if nap {
                shape(1,28,33,7,out.bed == "blanket" ? 0x9481e7:out.bed == "pillow" ? 0xea8ba9:shade)
                box(5,29,21,2,out.bed == "blanket" ? 0xc8beff:warm)
            } else {
                // Planted rear and forward paws alternate rather than moving
                // up and down in sync with the body.
                for near in [false,true] {
                    let q = (near ? 9:20)+(near ? step:-step)
                    let air = walking && (near ? p.gait < 4:p.gait >= 4)
                    let bottom = 34-(air ? lift:0)
                    shape(q,bottom-3,7,4,warm)
                    box(q+2,bottom-2,4,1,pale)
                    dot(q+5,bottom,copper)
                }
                if walking { shape(2,25-lift,6,5,warm) }
            }
            let coat = out.clothing
            let jacket = coat == "coat" ? gold:coat == "hoodie" ? 0x8a76f5:fur
            let seam = coat == "coat" ? honey:coat == "hoodie" ? 0x5a4eaf:shade
            if !nap {
                let ty = 21-lift
                shape(6,ty-5,22,16,seam)
                oval(7,ty-4,20,13,jacket)
                if coat == nil {
                    oval(x-6,ty-2,13,12,pale)
                    oval(x-4,ty,9,8,milk)
                } else {
                    box(9,ty+8,16,1,seam)
                    box(x,ty+3,1,6,seam)
                    box(x+1,ty+4,1,1,milk)
                    box(x+1,ty+7,1,1,milk)
                    box(x-6,ty+5,3,1,pale)
                }
                if let band = out.neck {
                    let tint = band == "scarf" ? red:band == "gold" ? gold:0x68cbea
                    box(8,ty,19,4,ink)
                    box(9,ty+1,17,2,tint)
                    if band == "scarf" {
                        let offset = step > 0 ? -1:0
                        box(4,ty+2,7,3,ink);box(2,ty+2+offset,4,3,ink)
                        box(4,ty+2,7,2,red);box(2,ty+2+offset,4,2,red);dot(3,ty+2+offset,pale)
                    } else {
                        shape(x-1,ty+2,3,3,gold);dot(x,ty+2,milk)
                    }
                } else if coat == nil {
                    for i in 0..<7 {
                        dot(x-7+i,ty+i/2,gold);dot(x+7-i,ty+i/2,gold)
                    }
                    shape(x-1,ty+3,3,3,gold);dot(x,ty+3,milk)
                }
            }
            for right in [false,true] {
                let ex = right ? x+3:x-12
                let ey = y-10-(right && p.twitch ? 1:0)
                shape(ex,ey,9,10,light)
                oval(ex+1,ey+1,7,8,fur)
                oval(ex+2,ey+2,5,6,copper)
                box(ex+3,ey+2,3,3,pink)
                box(ex+2,ey,4,1,0xd7b1a9)
            }
            // Cheeks form the silhouette even when the ears fold down.
            oval(x-12,y-8,24,16,ink)
            oval(x-14,y-3,28,13,ink)
            oval(x-11,y-7,22,14,fur)
            oval(x-13,y-2,26,11,fur)
            oval(x-11,y-1,22,9,shade)
            box(x-5,y-7,9,1,light);box(x-7,y-6,3,1,light)
            box(x-3,y-7,3,1,0xc9a6a2)
            let muzzle = x+dx
            let cheek = y+2+(nap ? 1:0)
            for right in [false,true] {
                let cx = x+(right ? 0:-12)
                oval(cx,cheek-2,12,8,pale)
                oval(cx+1,cheek-2,10,6,milk)
                let eye = muzzle+(right ? 4:-7)
                if p.blink {
                    box(eye-1,y,5,1,ink);box(eye,y+1,3,1,ink)
                    if !nap { box(eye,y-1,3,1,milk) }
                } else {
                    let h = p.curious ? 6:5
                    oval(eye-1,y-h+3,5,h+1,milk)
                    box(eye,y-h+3,3,h,ink)
                    box(eye+1,y+2,1,1,light)
                    dot(eye+1,y-h+3,0xffffff)
                    if !p.curious {
                        box(eye-1,y-3,5,1,pale)
                        dot(eye+(right ? -1:3),y-2,pale)
                    }
                }
                box(x+(right ? 8:-11),cheek+1,3,1,pink)
            }
            box(muzzle-2,cheek,4,2,ink)
            box(muzzle-1,cheek,2,1,pink)
            box(muzzle-1,cheek+1,2,2,ink)
            box(muzzle-3,cheek+3,6,1,ink)
            if !nap { box(muzzle-2,cheek+4,4,2,ink);box(muzzle-1,cheek+4,2,2,milk) }
            if p.gesture == "play" {
                box(x-7,y-9,14,2,ink);box(x-6,y-9,12,1,0x91acff)
                for xx in [x-13,x+9] {
                    box(xx,y-6,4,7,ink);shape(xx,y-2,4,7,0x8571f5);box(xx+1,y,2,3,0xcabfff)
                }
            }
            if !nap,let hat = out.hat {
                if hat == "crown" {
                    box(x-5,y-10,11,4,gold)
                    for a in [-5,0,4] { box(x+a,y-12,2,4,gold);dot(x+a,y-12,milk) }
                    box(x-1,y-9,3,2,red)
                } else if hat == "ribbon" {
                    shape(x-12,y-10,5,5,red);shape(x-7,y-9,5,5,red);box(x-8,y-8,2,2,pink)
                } else {
                    shape(x-6,y-10,12,6,0x6895ef)
                    box(x-4,y-6,14,2,ink);box(x-4,y-6,14,1,0x5ab6f7)
                }
            }
            if nap {
                shape(x-6,29,6,3,warm)
                shape(x+1,29,5,3,warm)
            } else {
                let feeding = p.gesture == "treat"
                let reach = feeding ? 3:0
                if feeding {
                    let food = out.food
                    let apple = food == "apple"
                    shape(x-4,y+8,9,8,apple ? red:food == "mint" ? 0x8bd583:0xf6ab51)
                    box(x-3,y+10,2,2,pale)
                    if apple { box(x+1,y+7,3,2,0x69c576);dot(x,y+7,ink) }
                    else { dot(x,y+12,copper);dot(x+2,y+10,copper);dot(x-1,y+14,copper) }
                }
                for near in [false,true] {
                    let raised = !near || p.gesture == "pet" ? p.pawLift : 0
                    let swing = p.gesture == "pet" ? 0 : raised / 2
                    let px = (near ? 7+reach:22-reach)+(walking ? (near ? -step:step)/2:0)+swing
                    let py = y+11+(walking ? (near ? step:-step)/2:0)-(p.curious ? 1:0)-raised
                    shape(px,py,5,4,warm)
                    box(px+1,py,3,2,pale)
                    dot(px+2,py+3,copper)
                }
            }
        }
    }
}
