import CoreGraphics
import Foundation

/// An icon that somebody carries to another place in the Dock.
struct DockCarry: Equatable {
    enum Place: Equatable {
        /// Among the items of the workspace, counted without the one that is carried.
        case at(Int)
        /// Where it comes from.
        case home
        /// Far from the row. Whoever lets go of it there takes it out of the Dock.
        case away
    }
    /// An item of the workspace, or an app that only runs. Such an app stays in the Dock once it stands among the items.
    let entry: DockEntry
    let pinned: Bool
    var place = Place.home

    /// The place in the row that stays empty as long as the icon is in the air.
    var slot: String { pinned || place != .home && place != .away ? entry.id.uuidString:"run."+entry.value }

    /// How the workspace looks if it stays there.
    func applied(to profile:DockProfile) -> DockProfile {
        var new = profile
        switch place {
        case .home: break
        case .away: if pinned { new.items.removeAll { $0.id == entry.id } }
        case .at(let i):
            new.items.removeAll { $0.id == entry.id }
            new.items.insert(entry,at:min(max(0,i),new.items.count))
        }
        return new
    }

    /// A place that the icon can take, and where its middle would be on the display.
    struct Stop: Equatable {
        let place: Place
        let middle: CGFloat
    }
    /// With no overflow or automatic separators between items, the tray
    /// stays centered and the carried slot just trades places with each
    /// neighbor. The existing rounded widths are the exact distances.
    static func stops(in g:DockGeometry,items:Range<Int>,carrying index:Int) -> [Stop] {
        guard items.contains(index),g.missing == 0,items.lowerBound >= 0,items.upperBound <= g.count else { return [] }
        var middle = g.starts[items.lowerBound]+g.widths[index]/2
        var result:[Stop] = []
        for i in items where i != index {
            result.append(.init(place:.at(result.count),middle:g.edge.vertical ? g.box.maxY-middle:g.box.minX+middle))
            middle += g.widths[i]+g.gap
        }
        result.append(.init(place:.at(result.count),middle:g.edge.vertical ? g.box.maxY-middle:g.box.minX+middle))
        return result
    }

    /// The nearest stop. The last one counts a little longer, so that nothing trembles in the middle between two of them.
    static func nearest(_ stops:[Stop],to middle:CGFloat,last:Place) -> Place? {
        stops.min { a,b in
            func far(_ s:Stop) -> CGFloat { abs(s.middle-middle)-(s.place == last ? 4:0) }
            return far(a) < far(b)
        }?.place
    }
}

/// Lets icons slide to their new places when the row changes.
final class DockShuffle {
    static let duration = 0.22
    private var places = [String:CGFloat](),slides = [String:(gap:CGFloat,since:TimeInterval)](),size:CGFloat = 0
    private(set) var resting = true

    private func rest(_ id:String,_ time:TimeInterval) -> CGFloat {
        guard let slide = slides[id] else { return 0 }
        let left = 1-(time-slide.since)/Self.duration
        return left <= 0 ? 0:slide.gap*CGFloat(pow(min(1,left),3))
    }
    /// How far everything still is from its place. The places are counted on the display, because the whole row moves when it gets longer.
    func look(_ row:[(id:String,place:CGFloat)],size:CGFloat,at time:TimeInterval,softly:Bool) -> [CGFloat] {
        // Icons of another size are another row.
        if size != self.size || !softly { slides.removeAll() }
        for (id,place) in row {
            guard softly,size == self.size,let old = places[id],abs(old-place) > 0.01 else { continue }
            slides[id] = (old+rest(id,time)-place,time)
        }
        self.size = size
        places = Dictionary(row.map { ($0.id,$0.place) },uniquingKeysWith:{ first,_ in first })
        slides = slides.filter { places[$0.key] != nil && time-$0.value.since < Self.duration }
        resting = slides.isEmpty
        return row.map { rest($0.id,time) }
    }
}
