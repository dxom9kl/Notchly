import Foundation
import CoreGraphics

/// Keep an independent copy when a widget is removed from its Dock profile.
/// Coordinates describe travel inside the working area. An edge-aligned
/// widget stays aligned after a display resolution or menu bar change.
struct DesktopPin: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var entry: DockEntry
    var profile: UUID
    var display: String
    var scale: Double
    var position: CGPoint

    init(entry: DockEntry, profile: UUID, display: String, scale: Double = 1) {
        id = UUID()
        self.entry = entry
        self.profile = profile
        self.display = display
        self.scale = Self.clamped(scale)
        position = CGPoint(x: 0, y: 1)
    }

    static func clamped(_ value: Double) -> Double {
        value.isFinite ? min(2, max(0.65, value)) : 1
    }

    static func restored(_ data: Data?) -> [DesktopPin] {
        guard let data, let decoded = try? JSONDecoder().decode([DesktopPin].self, from: data) else { return [] }
        var ids = Set<UUID>(), entries = Set<UUID>()
        return decoded.compactMap { pin in
            guard pin.entry.kind == .widget, pin.entry.valid,
                  ids.insert(pin.id).inserted, entries.insert(pin.entry.id).inserted else { return nil }
            var copy = pin
            copy.scale = clamped(copy.scale)
            return copy
        }
    }

    private func inset(_ area: CGRect) -> CGRect {
        let edge = min(16, min(area.height, area.width) / 8)
        return area.insetBy(dx: edge, dy: edge)
    }

    func frame(in area: CGRect) -> CGRect {
        let room = inset(area)
        let ratio = max(1, entry.units)
        let height = floor(min(88 * Self.clamped(scale), room.width / ratio, room.height))
        let width = floor(height * ratio)
        let x = room.minX + (room.width - width) * min(1, max(0, position.x))
        let y = room.minY + (room.height - height) * min(1, max(0, position.y))
        return CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
    }

    mutating func place(origin: CGPoint, in area: CGRect) {
        let room = inset(area), size = frame(in: area).size
        position = CGPoint(x: min(1, max(0, (origin.x - room.minX) / max(1, room.width - size.width))),
                           y: min(1, max(0, (origin.y - room.minY) / max(1, room.height - size.height))))
    }

    /// Try the free space immediately below or beside an existing tile first.
    /// This also works for a mixture of wide and square widgets.
    mutating func arrange(in area: CGRect, avoiding frames: [CGRect]) {
        let room = inset(area), size = frame(in: area).size
        let frames = frames.filter { room.intersects($0) }
        let columns = [room.minX] + frames.map { $0.maxX + 12 }.sorted()
        let rows = [room.maxY] + frames.map { $0.minY - 12 }.sorted(by: >)
        for y in rows where y - size.height >= room.minY {
            for x in columns where x + size.width <= room.maxX {
                let target = CGRect(origin: .init(x: x, y: y - size.height), size: size)
                if !frames.contains(where: { $0.insetBy(dx: -8, dy: -8).intersects(target) }) {
                    place(origin: target.origin, in: area)
                    return
                }
            }
        }
        // A full display should still leave the new pin reachable.
        let offset = CGFloat(18 * (frames.count % 8))
        place(origin: CGPoint(x: room.minX + offset, y: room.maxY - size.height - offset), in: area)
    }
}
