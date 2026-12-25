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

    init(area: CGRect, edge: DockEdge, size: CGFloat, length: CGFloat, zoom: CGFloat, spans: [CGFloat]) {
        self.edge = edge
        let limit = max(1, (edge.vertical ? area.height : area.width) * length - 12)
        let pad: CGFloat = 8, gap: CGFloat = 4
        let gain = max(0, min(1,zoom))
        let reserve = min(limit * 0.18, size * gain * 2.8)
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
    }
    /// Redistribute the growth of all neighbours, keeping the row centred.
    /// A wide widget uses a smaller scale to stay inside the same envelope.
    func tiles(pointer: CGFloat?) -> [Tile] {
        let increases = widths.indices.map { i -> CGFloat in
            guard let pointer, amplification > 0, widths[i] >= unit * 0.55 else { return 0 }
            let r = min(1, abs(pointer - center(i)) / (unit*2.3))
            return (1 + cos(.pi*r)) * 0.5 * amplification * unit
        }
        var advance = -increases.reduce(0,+) / 2
        return widths.indices.map { i in
            let growth = increases[i]
            defer { advance += growth }
            let nudge:CGFloat = amplification == 0 && pointer.flatMap(hit) == i && widths[i] >= unit * 0.55 ? min(4,unit*0.065):0
            return Tile(center: center(i) + advance + growth/2, scale: 1 + growth/widths[i], lift: growth * 0.62+nudge)
        }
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
