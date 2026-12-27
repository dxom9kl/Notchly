import SwiftUI
@main
struct HamsterSpriteTests {
    static func main() {
        typealias Pose = HamsterSprite.Pose
        typealias Outfit = HamsterSprite.Outfit
        let wardrobe:[Outfit] = [.init(),.init(clothing:"coat",neck:"scarf",bed:"pillow",food:"apple"),
            .init(clothing:"hoodie",neck:"gold",hat:"cap"),.init(neck:"collar",hat:"ribbon",bed:"blanket",food:"mint"),.init(hat:"crown")]
        var count = 0
        func raster(_ pose:Pose) -> Data {
            let frame = HamsterSprite.frame(pose)
            let bytes = frame.dataProvider!.data! as Data
            precondition(frame.width == 36 && frame.height == 36 && bytes.count == 36*36*4)
            let alpha = stride(from:3,to:bytes.count,by:4).map { bytes[$0] }
            precondition(alpha.allSatisfy { $0 == 0 || $0 == 255 } && alpha.filter { $0 != 0 }.count >= 360)
            let sample = HamsterSprite.Sample(pose)
            let box = CGRect(x:-1920,y:-145,width:27,height:27)
            precondition(!sample.contains(CGPoint(x:-1910,y:-145.1),in:box,mirrored:false))
            for y in 0..<36 {
                for x in 0..<36 {
                    let point = CGPoint(x:box.minX+(CGFloat(x)+0.5)*0.75,y:box.maxY-(CGFloat(y)+0.5)*0.75)
                    precondition(sample.contains(point,in:box,mirrored:false) == (alpha[y*36+x] != 0))
                    precondition(sample.contains(point,in:box,mirrored:true) == (alpha[y*36+35-x] != 0))
                }
            }
            count += 1
            return bytes
        }
        var walks = Set<Data>(),reactions = Set<Data>()
        for clothing in wardrobe {
            var greetings = Set<Data>()
            for tick in 0..<12 {
                let time = Double(tick)/12
                let pose = Pose(time:time,walking:true,asleep:false,curious:true,gesture:nil,outfit:clothing)
                precondition(!pose.walking && (0...8).contains(pose.pawLift))
                greetings.insert(raster(pose))
                let nap = Pose(time:time,walking:false,asleep:true,curious:true,gesture:nil,outfit:clothing)
                precondition(nap.pawLift == 0)
            }
            precondition(greetings.count >= 6)
            for frame in 0..<8 {
                let time = Double(frame)/12
                let pose = Pose(time:time,walking:true,asleep:false,curious:false,gesture:nil,outfit:clothing)
                let image = raster(pose)
                precondition(image == raster(pose))
                walks.insert(image)
                for action in ["play","pet","treat","walk"] {
                    let reaction = Pose(time:time,walking:true,asleep:false,curious:false,gesture:action,outfit:clothing)
                    if action == "treat" || action == "pet" { precondition(!reaction.walking) }
                    precondition((reaction.pawLift > 0) == (action == "pet"))
                    reactions.insert(raster(reaction))
                }
                let asleep = Pose(time:time,walking:true,asleep:true,curious:true,gesture:nil,outfit:clothing)
                precondition(!asleep.walking && asleep.blink)
                _ = raster(asleep)
            }
        }
        precondition(walks.count >= 17 && reactions.count > walks.count)
        print("PASS — \(count) locally drawn hamster poses, alpha and bounds, wardrobe, gait, interactions and nap")
    }
}
