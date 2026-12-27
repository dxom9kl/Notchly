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
    /// How big the icons can become before the row doesn't fit any longer.
    let largest: CGFloat
    /// How much of the edge the Dock takes, on the scale of the longest length that people can choose.
    let share: CGFloat
    let gap: CGFloat
    let pad: CGFloat
    let amplification: CGFloat
    let hover: DockHover

    /// Where a Dock may stand. macOS goes on keeping a strip for its own Dock although Notchly has hidden it,
    /// and exactly there belongs the one that takes its place.
    static func area(display:CGRect,free:CGRect,replacing:Bool) -> CGRect {
        guard replacing else { return free }
        return CGRect(x:display.minX,y:display.minY,width:display.width,height:max(1,free.maxY-display.minY))
    }
    private static let margin: CGFloat = 12, padding: CGFloat = 8, spacing: CGFloat = 4

    /// The room that growing icons need beside the row.
    static func reserve(_ limit: CGFloat, size: CGFloat, zoom: CGFloat, hover: DockHover) -> CGFloat {
        min(limit * (hover == .magnify ? 0.26:0.18), size * zoom * hover.stretch)
    }
    /// How long the row may be with icons of this size: at rest as long as people allow, and with grown icons it has to stay on the display.
    static func room(_ side: CGFloat, length: CGFloat, size: CGFloat, zoom: CGFloat, hover: DockHover) -> CGFloat {
        let whole = max(1, side - margin)
        return max(1, min(side * length - margin, whole - reserve(whole, size: size, zoom: max(0, min(1, zoom)), hover: hover)))
    }
    /// How long the row is with icons of this size.
    static func row(_ units: [CGFloat], size: CGFloat) -> CGFloat {
        2 * padding + units.reduce(0) { $0 + max(1, (size * $1).rounded()) } + spacing * CGFloat(max(0, units.count - 1))
    }

    init(area: CGRect, edge: DockEdge, size: CGFloat, length: CGFloat, zoom: CGFloat, hover: DockHover = .magnify, spans: [CGFloat]) {
        self.edge = edge
        self.hover = hover
        let side = edge.vertical ? area.height : area.width
        let pad = Self.padding, gap = Self.spacing
        let gain = max(0, min(1,zoom))
        let units = spans.map { max(0.12, min($0, 4)) }
        // The room is measured with the icons that are really there. Measured with the wish, it would shrink while people ask for bigger ones.
        func room(_ size: CGFloat) -> CGFloat { Self.room(side, length: length, size: size, zoom: gain, hover: hover) }
        let sizes = DockOptions.sizes
        var largest = sizes.upperBound
        if Self.row(units,size:largest) > room(largest) {
            // As the unit grows the row never gets shorter and the available
            // room never grows. Preserve the exact integer fit, including overflow.
            var lower = sizes.lowerBound, upper = largest
            while lower+1 < upper {
                let middle = ((lower+upper)/2).rounded(.down)
                if Self.row(units,size:middle) <= room(middle) { lower = middle }
                else { upper = middle }
            }
            largest = lower
        }
        self.largest = largest
        let fit = min(size, largest).rounded(.down)
        let limit = room(fit), complete = Self.row(units, size: fit) <= limit
        let available = max(1, limit - 2 * pad)
        var cursor = pad
        var offsets: [CGFloat] = [], widths: [CGFloat] = []
        for i in units.indices {
            let value = max(1, (fit * units[i]).rounded())
            // The menu needs a place too.
            if !complete, cursor - pad + value + gap + fit > available { break }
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
        self.share = min(1,(total + Self.margin)/max(1,side))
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
        func moved(by way: CGFloat) -> Tile { Tile(center:center+way,scale:scale,lift:lift,room:room) }
    }
    /// Icons grow the way they do in the Dock of macOS, which Apple describes in the patent US 7434177. Both edges of an icon
    /// move away from the pointer by S · sin(π/2 · d/W), where d is their distance, and beyond W by all of S.
    /// So the icon below the pointer gets its full size, and three neighbors on both sides follow in a bow. The gaps stay as they are.
    private var cell: CGFloat { unit + gap }
    private var reach: CGFloat { 3 * cell }
    private var push: CGFloat { amplification * unit / 2 / sin(.pi/2 * cell/2 / reach) }
    /// How far the row can leave its place at each end.
    var overhang: CGFloat { (hover == .magnify ? push:amplification * unit * 1.9).rounded(.up) + 8 }
    private func magnified(_ i: Int, _ pointer: CGFloat) -> CGFloat {
        func moved(_ distance: CGFloat) -> CGFloat { push * sin(.pi/2 * min(1, max(-1, distance/reach))) }
        let left = starts[i] - gap/2 - pointer, width = widths[i] + gap
        // Widgets are wider than any icon and would become huge. They grow by as much as an icon.
        return (moved(left + width) - moved(left)) * min(1, cell/width)
    }

    /// Several icons follow the pointer together.
    var waves: Bool { amplification > 0 && hover != .single }

    /// How far every icon is drawn out by a pointer, in points.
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
                let scale = widths[i] < unit * 0.55 ? 1:1 + pulls[i]/widths[i]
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

/// Draws the icons out the way the Dock of macOS does. Measured there on macOS 26: from the first moment the wave stands exactly
/// at the pointer, and only its height changes, within an eighth of a second and along half a cosine. It goes the same way,
/// at the place where the pointer has left the row.
final class DockSwell {
    static let duration = 0.125
    /// How far every icon is on its way up, and how far out it is at the end of it.
    private var ways: [Double] = [], full: [CGFloat] = []
    /// The way of the wave along the row, which only the keyboard sends it.
    private var from: CGFloat = 0, sent: CGFloat?, run = 1.0
    private var last: TimeInterval = 0
    private(set) var resting = true
    /// The middle of the wave. It stays after the pointer has gone.
    private(set) var place: CGFloat?

    private static func ease(_ way: Double) -> CGFloat { (1 - cos(.pi * way)) / 2 }

    /// Something begins to move. The time counts from now on, so the first picture already belongs to the way.
    func wake(at now: TimeInterval) {
        if resting { resting = false; last = now }
    }

    /// How far every icon is drawn out now.
    func look(at row: DockGeometry, pointer: CGFloat?, keyboard: CGFloat?, now: TimeInterval, softly: Bool) -> [CGFloat] {
        // After a hiccup the icons go on from where they are instead of jumping.
        let step = !softly ? 1:resting ? 0:min(1.0/30, max(0, now - last)) / Self.duration
        last = max(last, now)
        resting = true
        if let target = keyboard ?? pointer {
            // The pointer has the wave right below itself. The keyboard sends it from one icon to the next, and in the end back.
            if keyboard != sent { from = place ?? target; run = ways.contains { $0 > 0 } ? 0:1; sent = keyboard }
            run = min(1, run + step)
            place = run < 1 ? from + (target - from) * Self.ease(run):target
            if run < 1 { resting = false }
        }
        let wanted = row.pulls(pointer:place), touched = pointer != nil || keyboard != nil
        // A wave rises as a whole. Otherwise every icon goes its own way, because the pointer lifts one after the other.
        let goals = wanted.map { touched && (row.waves || $0 > 0) ? 1.0:0 }
        if ways.count != goals.count {
            // An app that opens below the pointer changes the row. The wave stays as high as it was.
            ways = row.waves ? goals.map { _ in ways.first ?? 0 }:goals
            full = wanted
        }
        for i in ways.indices {
            ways[i] = ways[i] < goals[i] ? min(goals[i], ways[i] + step):max(goals[i], ways[i] - step)
            if row.waves || wanted[i] > 0 { full[i] = wanted[i] }
            if ways[i] != goals[i] { resting = false }
        }
        return zip(full, ways).map { $0 * Self.ease($1) }
    }
}
