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
            count += 1
            return bytes
        }
        var walks = Set<Data>(),reactions = Set<Data>()
        for clothing in wardrobe {
            for frame in 0..<8 {
                let time = Double(frame)/12
                let pose = Pose(time:time,walking:true,asleep:false,curious:false,gesture:nil,outfit:clothing)
                let image = raster(pose)
                precondition(image == raster(pose))
                walks.insert(image)
                for action in ["play","pet","treat","walk"] {
                    let reaction = Pose(time:time,walking:true,asleep:false,curious:false,gesture:action,outfit:clothing)
                    if action == "treat" || action == "pet" { precondition(!reaction.walking) }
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
