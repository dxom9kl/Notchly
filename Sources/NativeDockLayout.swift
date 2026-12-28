import Foundation

/// A read-only measurement. The macOS Dock is the follower: none of its
/// positions or duplicate tiles are fed back into Notchly's layout.
struct NativeDockLayout: Equatable, Sendable {
    enum Status:Equatable {
        case off, access, otherEdge, measuring, unavailable, matched(Int,Int)
    }
    struct App:Equatable,Sendable {
        let path:String
        let identifier:String?
        var finder:Bool { identifier == "com.apple.finder" || path == "/System/Library/CoreServices/Finder.app" }
    }
    struct Tile:Equatable,Sendable {
        let app:App
        let frame:CGRect
    }
    let edge:DockEdge
    let tiles:[Tile]

    /// Distances refer to the resting icon, even while hover magnification
    /// changes the artwork. A single native tile can match only one icon.
    func status(for targets:[Tile]) -> Status {
        var remaining = tiles
        var count = 0
        for target in targets {
            let center = edge.vertical ? target.frame.midY : target.frame.midX
            let radius = (edge.vertical ? target.frame.height : target.frame.width) / 2
            let exact = remaining.indices.filter { remaining[$0].app.path == target.app.path }
            var candidates = exact
            if exact.isEmpty,let id = target.app.identifier,!id.isEmpty {
                let sameID = remaining.indices.filter { remaining[$0].app.identifier == id }
                if sameID.count == 1,targets.filter({ $0.app.identifier == id }).count == 1 { candidates = sameID }
            }
            func distance(_ i:Int) -> CGFloat {
                let f = remaining[i].frame
                return abs((edge.vertical ? f.midY:f.midX) - center)
            }
            guard let i = candidates.min(by:{ distance($0) < distance($1) }),
                  !remaining[i].frame.isEmpty,distance(i) <= radius else { continue }
            remaining.remove(at:i)
            count += 1
        }
        return targets.isEmpty ? .unavailable:.matched(count,targets.count)
    }

    struct Plan:Equatable,Sendable {
        struct Entry:Equatable,Sendable {
            let app:App
            let halfSpaces:Int
        }
        let size:Double
        let entries:[Entry]
        let trailing:Int
        private let extra:Int

        /// macOS adds an inset on both sides of each tile. At 48 points
        /// the inset goes from 1 to 2. Pick an attainable pitch, then fit
        /// the separator, Trash and any unmatched processes at the far end.
        static func pitch(_ size:Double) -> Double { size + 2 * max(1,(size / 32).rounded()) }

        init?(targets:[Tile],edge:DockEdge,display:CGRect,step:CGFloat,extra:Int) {
            guard !display.isEmpty,!display.isInfinite,step.isFinite,(16...160).contains(step),
                  !targets.isEmpty,targets.count <= 192,(0...192).contains(extra) else { return nil }
            let size = (16...128).min { abs(Self.pitch(Double($0))-step) < abs(Self.pitch(Double($1))-step) }!
            self.size = Double(size)
            self.extra = extra
            let pitch = Self.pitch(self.size)
            var entries = [Entry]()
            var seen = Set<String>()
            var first:CGFloat?
            var last:CGFloat?
            // Finder is always first in macOS, even if hidden in Notchly.
            var index = 0.0
            var offsets = [CGFloat]()
            for tile in targets {
                let frame = tile.frame
                let center = edge.vertical ? display.midY-frame.midY:frame.midX-display.midX
                guard center.isFinite,!frame.isEmpty,frame.intersects(display),center >= (last ?? center),
                      tile.app.path.hasPrefix("/"),tile.app.path.lowercased().hasSuffix(".app") else { return nil }
                guard seen.insert(tile.app.path).inserted else { continue }
                if tile.app.finder {
                    offsets.append(-center)
                } else {
                    let gap = first.map { (center-$0)/step-index-1 } ?? 0
                    guard gap.isFinite,abs(gap) < 384 else { return nil }
                    let halves = max(0,Int((2*gap).rounded()))
                    entries.append(Entry(app:tile.app,halfSpaces:halves))
                    index += 1 + Double(halves)/2
                    offsets.append(index * pitch - center)
                }
                if first == nil { first = center - index * step }
                last = center
            }
            guard let lo = offsets.min(),let hi = offsets.max() else { return nil }
            // Center the worst two residuals around zero. Each half-spacer
            // on the right moves all native targets left by a quarter pitch.
            let slots = index + Double(extra) + 1.45
            let halves = 2 * ((lo + hi) / pitch - slots)
            guard halves.isFinite,abs(halves) < 768 else { return nil }
            self.entries = entries
            trailing = max(0,Int(halves.rounded()))
        }

        /// Newly launched apps naturally appear after the fixed part of
        /// the system row. Leave them dynamic until their order diverges.
        func accommodates(_ next:Self) -> Bool {
            // An extra process (e.g. another browser profile) could land
            // between the last static app and a newly appended tile.
            self == next || (extra == 0 && next.extra == 0 && size == next.size && trailing == next.trailing &&
            next.entries.starts(with:entries) && next.entries.dropFirst(entries.count).allSatisfy { $0.halfSpaces == 0 }
            )
        }

        func overlay() throws -> DockPins {
            func spaces(_ halves:Int) -> [[String:Any]] {
                (0..<(halves/2 + halves%2)).map { i in
                    ["tile-type":i < halves/2 ? "spacer-tile":"small-spacer-tile","tile-data":[:] as [String:Any]]
                }
            }
            var apps = [[String:Any]]()
            for entry in entries {
                apps += spaces(entry.halfSpaces)
                let url = URL(fileURLWithPath:entry.app.path,isDirectory:true)
                var data:[String:Any] = ["file-data":["_CFURLString":url.absoluteString,"_CFURLStringType":15] as [String:Any],
                                         "file-type":41,"file-label":url.deletingPathExtension().lastPathComponent]
                data["bundle-identifier"] = entry.app.identifier
                apps.append(["tile-type":"file-tile","tile-data":data])
            }
            return try DockPins(apps:DockList(apps),others:DockList(spaces(trailing)))
        }
    }
}
