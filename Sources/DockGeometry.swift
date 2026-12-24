import Foundation
import CoreGraphics

/// Screen coordinates use AppKit's origin. Along the bar, zero is the leading
/// edge (the top for vertical bars). Hit testing always uses the unmagnified row.
struct DockGeometry: Equatable {
    let edge: DockEdge
    let box: CGRect
    let unit: CGFloat
    let starts: [CGFloat]
    let widths: [CGFloat]
    let count: Int
    let missing: Int
    let gap: CGFloat
    let pad: CGFloat
    let amplification: CGFloat
    let hover: DockHover

    /// The room that growing icons need beside the row.
    /// Where a Dock may stand. macOS goes on keeping a strip for its own Dock although Notchly has hidden it,
    /// and exactly there belongs the one that takes its place.
    static func area(display:CGRect,free:CGRect,replacing:Bool) -> CGRect {
        guard replacing else { return free }
        return CGRect(x:display.minX,y:display.minY,width:display.width,height:max(1,free.maxY-display.minY))
    }
    static func reserve(_ limit: CGFloat, size: CGFloat, zoom: CGFloat, hover: DockHover) -> CGFloat {
        min(limit * (hover == .magnify ? 0.26:0.18), size * zoom * hover.stretch)
    }

    init(area: CGRect, edge: DockEdge, size: CGFloat, length: CGFloat, zoom: CGFloat, hover: DockHover = .magnify, spans: [CGFloat]) {
        self.edge = edge
        self.hover = hover
        let limit = max(1, (edge.vertical ? area.height : area.width) * length - 12)
        let pad: CGFloat = 8, gap: CGFloat = 4
        let gain = max(0, min(1,zoom))
        let reserve = Self.reserve(limit, size: size, zoom: gain, hover: hover)
        let available = max(1, limit - 2 * pad - reserve)
        let units = spans.map { max(0.12, min($0, 4)) }
        var fit = min(size, (available - CGFloat(max(0, units.count - 1)) * gap) / max(1,units.reduce(0,+)))
        fit = max(min(size, 32),fit.rounded(.down))
        var cursor = pad
        var offsets: [CGFloat] = [], widths: [CGFloat] = []
        for i in units.indices {
            let value = max(1, (fit * units[i]).rounded())
            let more = i + 1 < units.count ? fit + gap : 0
            if cursor - pad + value + more > available { break }
            offsets.append(cursor)
            widths.append(value)
            cursor += value + gap
        }
        self.count = offsets.count
        self.missing = spans.count - offsets.count
        // The last visible item opens the overflow. An empty profile keeps a way in.
        if offsets.count != spans.count || spans.isEmpty {
            let extra = min(available,fit)
            offsets.append(cursor)
            widths.append(extra)
            cursor += extra + gap
        }
        self.starts = offsets
        self.widths = widths
        self.unit = fit
        self.gap = gap
        self.pad = pad
        self.amplification = gain
        let total = min(limit,cursor + pad - gap)
        let depth = min(fit + 2*pad, edge.vertical ? area.width : area.height)
        let w = edge.vertical ? depth : total, h = edge.vertical ? total : depth
        let x = edge == .bottom ? area.midX - w/2 : edge == .left ? area.minX + 6 : area.maxX - w - 6
        let y = edge == .bottom ? area.minY + 6 : area.midY - h/2
        self.box = CGRect(x: x.rounded(), y: y.rounded(), width: w, height: h).contained(in: area)
    }

    var span: CGFloat { edge.vertical ? box.height : box.width }
    var cross: CGFloat { edge.vertical ? box.width : box.height }
    // Match the leading-inclusive, trailing-exclusive interval used by hit().
    // On side panels the leading edge is maxY in AppKit coordinates.
    func contains(_ point: CGPoint) -> Bool {
        if !edge.vertical { return box.contains(point) }
        return point.x >= box.minX && point.x < box.maxX && point.y <= box.maxY && point.y > box.minY
    }
    func center(_ i: Int) -> CGFloat { starts[i] + widths[i] / 2 }
    func hit(_ point: CGFloat) -> Int? {
        guard point >= 0, point < span else { return nil }
        return widths.indices.first { point >= starts[$0] - gap/2 && point < starts[$0]+widths[$0]+gap/2 }
    }
    func anchor(_ i: Int) -> CGRect {
        guard widths.indices.contains(i) else { return box }
        if edge.vertical { return .init(x: box.minX, y: box.maxY-starts[i]-widths[i], width: box.width, height: widths[i]) }
        return .init(x: box.minX+starts[i], y: box.minY, width: widths[i], height: box.height)
    }
    struct Tile: Equatable {
        let center, scale, lift: CGFloat
        /// The length that belongs to it along the bar, together with half of the gap on both sides.
        var room: CGFloat = 0
    }
    /// Icons grow the way they do in the Dock of macOS, which Apple describes in the patent US 7434177. Both edges of an icon
    /// move away from the pointer by S · sin(π/2 · d/W), where d is their distance, and beyond W by all of S.
    /// So the icon below the pointer gets its full size, and three neighbors on both sides follow in a bow.
    private var cell: CGFloat { unit + gap }
    private var reach: CGFloat { 3 * cell }
    private var push: CGFloat { amplification * cell / 2 / sin(.pi/2 * cell/2 / reach) }
    /// How far the row can leave its place at each end.
    var overhang: CGFloat { (hover == .magnify ? push:amplification * unit * 1.9).rounded(.up) + 8 }
    private func magnified(_ i: Int, _ pointer: CGFloat) -> CGFloat {
        func moved(_ distance: CGFloat) -> CGFloat { push * sin(.pi/2 * min(1, max(-1, distance/reach))) }
        let left = starts[i] - gap/2 - pointer, width = widths[i] + gap
        // Widgets are wider than any icon and would become huge. They grow by as much as an icon.
        return (moved(left + width) - moved(left)) * min(1, cell/width)
    }

    /// How far every icon is drawn out by a pointer, in points. With magnification the gap around it grows too.
    func pulls(pointer: CGFloat?) -> [CGFloat] {
        if hover == .magnify && amplification > 0 { return widths.indices.map { i in pointer.map { magnified(i, $0) } ?? 0 } }
        let target = pointer.flatMap(hit), most = amplification * unit
        return widths.indices.map { i in
            guard let pointer, widths[i] >= unit * 0.55 else { return 0 }
            if amplification == 0 { return i == target ? min(4,unit*0.065):0 }
            if hover == .single { return i == target ? most:0 }
            // A wave passes along the whole width of a widget, growing begins in its middle.
            let wide = hover == .wave ? max(0, widths[i] - unit) / 2:0
            let r = min(1, max(0, abs(pointer - center(i)) - wide) / (unit*2.3))
            return (1 + cos(.pi*r)) * 0.5 * most
        }
    }
    func tiles(pointer: CGFloat?) -> [Tile] { tiles(pulls(pointer:pointer),around:pointer) }

    /// The row while icons are drawn out. What lies below the pointer stays there and everything else moves aside,
    /// so people always hit what they see, also at both ends and on the way.
    func tiles(_ pulls: [CGFloat], around pointer: CGFloat?) -> [Tile] {
        guard pulls.count == widths.count else { return widths.indices.map { Tile(center:center($0),scale:1,lift:0,room:widths[$0] + gap) } }
        if amplification == 0 || hover == .wave {
            // The words of a wide widget are made for the ground of the Dock and stay on it.
            return widths.indices.map { Tile(center: center($0), scale: 1, lift: widths[$0] > unit*1.3 ? min(pulls[$0], pad*0.6):pulls[$0], room: widths[$0] + gap) }
        }
        if hover == .magnify {
            var edges = [starts.first.map { $0 - gap/2 } ?? 0]
            for i in widths.indices { edges.append(edges[i] + widths[i] + gap + pulls[i]) }
            var back: CGFloat = 0
            if let pointer, let i = widths.indices.last(where: { pointer >= starts[$0] - gap/2 }) ?? widths.indices.first {
                let from = starts[i] - gap/2, inside = min(1, max(0, (pointer - from) / (widths[i] + gap)))
                back = from + inside * (widths[i] + gap) - edges[i] - inside * (widths[i] + gap + pulls[i])
            }
            return widths.indices.map { i in
                // A divider gets more room, but stays a thin line.
                let scale = widths[i] < unit * 0.55 ? 1:1 + pulls[i]/(widths[i] + gap)
                return Tile(center: (edges[i] + edges[i+1])/2 + back, scale: scale, lift: (scale - 1) * unit/2, room: edges[i+1] - edges[i])
            }
        }
        var moved: [CGFloat] = [], advance: CGFloat = 0
        for i in widths.indices { moved.append(starts[i] + advance); advance += pulls[i] }
        // Where the place below the pointer went, and the way back.
        var back: CGFloat = 0
        if let pointer, let i = widths.indices.last(where: { pointer >= starts[$0] }) {
            let inside = min(1, (pointer - starts[i]) / widths[i])
            back = starts[i] - moved[i] - inside * pulls[i]
        }
        return widths.indices.map { i in
            let scale = 1 + pulls[i]/widths[i]
            // The lower edge stays on its line, as an icon grows from there.
            return Tile(center: moved[i] + back + (widths[i] + pulls[i])/2, scale: scale, lift: (scale - 1) * unit/2, room: widths[i] + pulls[i] + gap)
        }
    }
    /// What the ground has to cover, along the bar.
    func extent(_ tiles: [Tile]) -> (start: CGFloat, length: CGFloat) {
        guard let first = tiles.first, let last = tiles.last, tiles.count == widths.count else { return (0, span) }
        let start = first.center - first.room/2 - (starts[0] - gap/2)
        let end = last.center + last.room/2 + (span - starts[starts.count-1] - widths[widths.count-1] - gap/2)
        return (start, max(1, end - start))
    }
    static func popover(size: CGSize, from anchor: CGRect, edge: DockEdge, area: CGRect, gap: CGFloat = 10, tray: CGRect? = nil) -> CGRect {
        var p = CGPoint(x: anchor.midX-size.width/2, y: anchor.midY-size.height/2)
        switch edge {
        case .bottom: p.y = anchor.maxY+gap
        case .left: p.x = anchor.maxX+gap
        case .right: p.x = anchor.minX-size.width-gap
        }
        // Leave room for the shoulders where a card joins either end.
        // A short Dock may be narrower than a calendar or a terminal.
        if let tray {
            let along = edge.vertical ? tray.height:tray.width
            let card = edge.vertical ? size.height:size.width
            let spare = max(0,(along-card)/2)
            let shoulder = min(spare, max(18,min(32,0.06*along)))
            if spare > 0 {
                if edge.vertical { p.y = min(tray.maxY-card-shoulder,max(tray.minY+shoulder,p.y)) }
                else { p.x = min(tray.maxX-card-shoulder,max(tray.minX+shoulder,p.x)) }
            } else if edge.vertical { p.y = tray.midY-card/2 }
            else { p.x = tray.midX-card/2 }
        }
        return CGRect(origin:p, size:size).contained(in: area.insetBy(dx: 6, dy: 6))
    }
}

private extension CGRect {
    func contained(in area: CGRect) -> CGRect {
        let w = min(width, area.width), h = min(height, area.height)
        let x = min(area.maxX-w, max(area.minX,minX.rounded()))
        let y = min(area.maxY-h, max(area.minY,minY.rounded()))
        return CGRect(x:x,y:y,width:w,height:h)
    }
}

/// Draws every icon out softly. Each one has a spring of its own that never swings over, so the row neither jumps
/// when the pointer arrives nor trembles while it moves along.
final class DockSwell {
    private var sizes: [CGFloat] = [], speeds: [CGFloat] = [], last: TimeInterval?
    private var elapsed: TimeInterval = 0, touched = false
    private(set) var resting = true
    /// After this time nothing is left between the pointer and the icons.
    private static let arrival = 0.6

    /// `touched` says whether something points at the row. Arriving and leaving take a little longer than moving along.
    /// `closely` is the way of macOS: the icons rise once, and from then on they stay at the pointer without any delay.
    func follow(_ wanted: [CGFloat], touched: Bool, at now: TimeInterval, softly: Bool, closely: Bool = false) -> [CGFloat] {
        if touched != self.touched { self.touched = touched; elapsed = 0 }
        guard softly, sizes.count == wanted.count else {
            sizes = wanted; speeds = wanted.map { _ in 0 }; last = now; resting = true
            return sizes
        }
        // After a pause the first step is a short one.
        let time = min(1.0/30, max(0, now - (last ?? now)))
        last = resting ? now:last.map { max($0, now) } ?? now
        elapsed += time
        if closely && touched && elapsed >= Self.arrival {
            sizes = wanted; speeds = wanted.map { _ in 0 }; resting = true
            return sizes
        }
        if resting && zip(sizes, wanted).allSatisfy({ abs($0 - $1) < 0.05 }) { return sizes }
        if resting { resting = false; return sizes }
        guard time > 0 else { return sizes }
        // The springs get harder on the way up, so the moment when they let go can't be seen.
        let pace: CGFloat = !touched ? 15:closely ? 14 + 40 * pow(elapsed/0.36, 3):elapsed > 0.28 ? 27:15
        var quiet = true
        let fade = exp(-pace * time)
        for i in sizes.indices {
            let away = sizes[i] - wanted[i], push = speeds[i] + pace * away
            sizes[i] = wanted[i] + (away + push * time) * fade
            speeds[i] = (speeds[i] - pace * push * time) * fade
            if abs(sizes[i] - wanted[i]) > 0.05 || abs(speeds[i]) > 0.5 { quiet = false }
        }
        if quiet {
            sizes = wanted; speeds = wanted.map { _ in 0 }; resting = true
            if touched { elapsed = max(elapsed, Self.arrival) }
        }
        return sizes
    }
}
