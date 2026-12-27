import CoreGraphics
import Foundation

@main
struct DockCarryTests {
    static func main() {
        // Where an icon lands: every place, home, and out of the Dock.
        let apps = ["A","B","C","D"].map { DockEntry.app("/Applications/\($0).app") }
        var profile = DockProfile(.empty)
        profile.items = apps
        func names(_ p:DockProfile) -> String { p.items.map { String($0.value.dropFirst(14).prefix(1)) }.joined() }
        for (place,result) in [(DockCarry.Place.home,"ABCD"),(.at(0),"BACD"),(.at(1),"ABCD"),(.at(2),"ACBD"),(.at(3),"ACDB"),(.at(99),"ACDB"),(.away,"ACD")] {
            let carry = DockCarry(entry:apps[1],pinned:true,place:place)
            precondition(names(carry.applied(to:profile)) == result && carry.slot == apps[1].id.uuidString,"\(place) \(names(carry.applied(to:profile)))")
        }
        // An app that only runs gets a place in the Dock, or goes on running as before.
        let guest = DockEntry.app("/Applications/G.app")
        for (place,result,slot) in [(DockCarry.Place.home,"ABCD","run./Applications/G.app"),(.away,"ABCD","run./Applications/G.app"),(.at(2),"ABGCD",guest.id.uuidString)] {
            let carry = DockCarry(entry:guest,pinned:false,place:place)
            precondition(names(carry.applied(to:profile)) == result && carry.slot == slot)
        }
        // The settings put a whole order in, also when something has come or gone meanwhile.
        var other = profile
        other.arrange([apps[3].id,UUID(),apps[0].id,apps[1].id])
        precondition(names(other) == "DABC" && other.items.count == 4)
        // The nearest place wins, and in the middle between two of them nothing trembles.
        let stops = (0..<4).map { DockCarry.Stop(place:.at($0),middle:100+CGFloat($0)*52) }
        for (x,last,result) in [(CGFloat(-900),DockCarry.Place.at(2),0),(100,.at(0),0),(125,.at(0),0),(127,.at(0),0),(127,.at(1),1),(131,.at(0),1),(125,.at(1),1),(121,.at(1),0),(900,.at(0),3)] {
            precondition(DockCarry.nearest(stops,to:x,last:last) == .at(result),"\(x) \(last)")
        }
        precondition(DockCarry.nearest([],to:0,last:.home) == nil)

        // Compare every candidate against a fresh layout. Include fixed slots
        // before and after the pins, uneven widgets and vertical screen origins.
        let spans:[CGFloat] = [1,1,2.95,0.24,1.67,1,0.24,1]
        let pins = 2..<6
        for edge in DockEdge.allCases {
            for side:CGFloat in [240,372,581,1200] {
                let area = CGRect(x:-850,y:83,width:side,height:side)
                func layout(_ units:[CGFloat]) -> DockGeometry {
                    DockGeometry(area:area,edge:edge,size:47,length:0.92,zoom:0.35,spans:units)
                }
                let base = layout(spans)
                var linear = DockOptions.sizes.upperBound
                while linear > DockOptions.sizes.lowerBound,
                      DockGeometry.row(spans,size:linear) > DockGeometry.room(side,length:0.92,size:linear,zoom:0.35,hover:.magnify) {
                    linear -= 1
                }
                precondition(base.largest == linear)
                for from in pins {
                    let projected = DockCarry.stops(in:base,items:pins,carrying:from)
                    if base.missing > 0 { precondition(projected.isEmpty); continue }
                    precondition(projected.count == pins.count)
                    for (offset,to) in pins.enumerated() {
                        var moved = spans
                        let span = moved.remove(at:from)
                        moved.insert(span,at:to)
                        let target = layout(moved).anchor(to)
                        precondition(projected[offset] == .init(place:.at(offset),middle:edge.vertical ? target.midY:target.midX))
                    }
                }
            }
        }

        // Neighbors slide to their new places, starting where they are, and stand still in the end.
        let shuffle = DockShuffle()
        func look(_ ids:String,_ time:TimeInterval,start:CGFloat = 0,size:CGFloat = 48,softly:Bool = true) -> [CGFloat] {
            shuffle.look(ids.enumerated().map { (String($1),start+CGFloat($0)*52) },size:size,at:time,softly:softly)
        }
        precondition(look("ABCD",0) == [0,0,0,0] && shuffle.resting)
        precondition(look("ACBD",1) == [0,52,-52,0] && !shuffle.resting,"In the first moment nothing has moved")
        var last = look("ACBD",1)
        for frame in 1...13 {
            let next = look("ACBD",1+Double(frame)/60)
            precondition(next[1] >= 0 && next[1] < last[1] && next[2] == -next[1] && last[1]-next[1] < 12,"\(frame) \(next)")
            last = next
        }
        precondition(look("ACBD",1.23) == [0,0,0,0] && shuffle.resting)
        // Turning back halfway starts from where the icons are.
        _ = look("ABCD",2)
        let half = look("ABCD",2.05),back = look("ACBD",2.05)
        precondition(abs((52+half[1])-(104+back[2])) < 0.001,"\(half) \(back)")
        _ = look("ACBD",3)
        // A longer row moves as a whole. Another size or no animations change everything at once.
        precondition(look("ACBDE",4,start:-26) == [26,26,26,26,0])
        precondition(look("ACBDE",4.1,start:-20,size:40) == [0,0,0,0,0] && shuffle.resting)
        precondition(look("EACBD",5,start:-20,size:40,softly:false) == [0,0,0,0,0] && shuffle.resting)
        print("PASS — every place, apps that only run, the nearest stop and icons that slide")
    }
}
