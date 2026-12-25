import AppKit
import Combine

/// Serialize the CPU work when an entire Dock or icon browser appears.
private actor GhoulPainter {
    static let shared = GhoulPainter()

    func paint(_ key: String, source: CGImage? = nil) -> CGImage? {
        GhoulMetal.render(key:key,source:source)
    }
}

@MainActor
final class GhoulTileCache {
    static let shared = GhoulTileCache()

    @MainActor
    final class Tile: ObservableObject {
        @Published private(set) var image: CGImage?
        fileprivate weak var original: NSImage?
        fileprivate var last: UInt64 = 0

        fileprivate init(key: String, source: NSImage?) {
            original = source
            Task { [weak self] in
                guard self != nil else { return }
                if !key.isEmpty, let art = await GhoulPainter.shared.paint(key) {
                    self?.image = art
                    return
                }
                // NSWorkspace icons are AppKit objects. Only pass an immutable
                // snapshot across the actor boundary for unrecognized artwork.
                var size = CGRect(x:0,y:0,width:GhoulMetal.side,height:GhoulMetal.side)
                guard let snapshot = self?.original?.cgImage(forProposedRect:&size,context:nil,hints:nil) else { return }
                let derived = await GhoulPainter.shared.paint("",source:snapshot)
                self?.image = derived
            }
        }
    }

    private struct Key: Hashable {
        let name: String
        let image: ObjectIdentifier?
    }

    // 80 × 192² RGBA pixels use at most 11.25 MiB, independent of hover scale.
    private var cache: [Key:Tile] = [:]
    private var generation: UInt64 = 0
    private let capacity: Int
    var count: Int { cache.count }

    init(capacity: Int = 80) { self.capacity = min(80,max(1,capacity)) }

    func tile(_ name: String, source: NSImage?) -> Tile {
        let key = Key(name:name,image:source.map(ObjectIdentifier.init))
        generation &+= 1
        if let hit = cache[key], hit.original === source {
            hit.last = generation
            return hit
        }
        if cache.count >= capacity, let oldest = cache.min(by:{ $0.value.last < $1.value.last }) {
            cache.removeValue(forKey:oldest.key)
        }
        let tile = Tile(key:name,source:source)
        tile.last = generation
        cache[key] = tile
        return tile
    }
}
