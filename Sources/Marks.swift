import AppKit

/// Colors for drawing on a screenshot.
enum Ink: String, Codable, CaseIterable {
    case red, amber, green, blue, lilac, white, black

    var color: NSColor {
        switch self {
        case .red: NSColor(srgbRed: 1, green: 0.27, blue: 0.31, alpha: 1)
        case .amber: NSColor(srgbRed: 1, green: 0.79, blue: 0.20, alpha: 1)
        case .green: NSColor(srgbRed: 0.18, green: 0.80, blue: 0.46, alpha: 1)
        case .blue: NSColor(srgbRed: 0.20, green: 0.58, blue: 1, alpha: 1)
        case .lilac: NSColor(srgbRed: 185 / 255, green: 162 / 255, blue: 1, alpha: 1)
        case .white: .white
        case .black: NSColor(srgbRed: 0.07, green: 0.07, blue: 0.08, alpha: 1)
        }
    }
    /// What is readable on this color and visible around it.
    var contrast: NSColor { [.amber, .green, .lilac, .white].contains(self) ? Self.black.color : .white }
}

/// Something that was drawn on a screenshot. Its points are where people see them: in points of the display, from its upper left corner.
struct Mark: Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable { case arrow, line, box, oval, pen, marker, text, number, blur }
    enum Size: Int, Codable, CaseIterable { case small, medium, large }

    var id = UUID()
    let kind: Kind
    var points: [CGPoint]
    var ink = Ink.red
    var size = Size.medium
    var text = ""
    var number = 0

    /// How thick the lines are, for a blur how big its squares.
    var line: CGFloat {
        let step = size.rawValue
        return switch kind {
        case .marker: [14, 22, 34][step]
        case .blur: [8, 12, 18][step]
        default: [3, 5, 8][step]
        }
    }
    var font: NSFont {
        let height: CGFloat = [17, 25, 38][size.rawValue], plain = NSFont.systemFont(ofSize: height, weight: .bold)
        return plain.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: height) } ?? plain
    }
    var badge: CGFloat { [22, 30, 42][size.rawValue] }

    /// The box between the first and the last point.
    var box: CGRect {
        guard let a = points.first, let b = points.last else { return .null }
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
    /// Everything that the mark covers.
    var frame: CGRect {
        switch kind {
        case .text: return CGRect(origin: points[0], size: MarkPainter.words(self).size())
        case .number: return CGRect(x: points[0].x - badge / 2, y: points[0].y - badge / 2, width: badge, height: badge)
        case .blur, .box, .oval: return box
        case .arrow, .line: return box.insetBy(dx: -line * 2, dy: -line * 2)
        case .pen, .marker:
            return points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }.insetBy(dx: -line / 2, dy: -line / 2)
        }
    }
    /// With the room for shadows and thick lines. This has to be drawn again after a change.
    var reach: CGRect { frame.insetBy(dx: -line - 10, dy: -line - 10) }
    /// A click without a drag makes nothing of these.
    var isTooSmall: Bool {
        switch kind {
        case .text: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .number: false
        case .blur, .box, .oval: box.width < 4 || box.height < 4
        case .arrow, .line: hypot(box.width, box.height) < 6
        case .pen, .marker: points.count < 2
        }
    }

    func moved(by step: CGSize) -> Self {
        var mark = self
        mark.points = points.map { CGPoint(x: $0.x + step.width, y: $0.y + step.height) }
        return mark
    }

    /// Whether a click there means this mark. An empty box is taken by its edge, so that what is inside stays in reach.
    func contains(_ point: CGPoint) -> Bool {
        let near = max(8, line)
        switch kind {
        case .text, .number, .blur: return frame.insetBy(dx: -4, dy: -4).contains(point)
        case .box, .oval:
            guard box.insetBy(dx: -near, dy: -near).contains(point) else { return false }
            let hole = box.insetBy(dx: near, dy: near)
            return hole.isNull || hole.isEmpty || !hole.contains(point)
        case .arrow, .line, .pen, .marker:
            return zip(points, points.dropFirst()).contains { Self.distance(point, $0, $1) <= near }
        }
    }

    static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy
        let t = length == 0 ? 0 : max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length))
        return hypot(p.x - a.x - t * dx, p.y - a.y - t * dy)
    }
}

/// The marks on one screenshot, and the way back.
struct Drawing: Equatable {
    private(set) var marks: [Mark] = []
    private var past: [[Mark]] = [], future: [[Mark]] = []

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }
    /// Steps count on by themselves, also after one of them was removed.
    var nextNumber: Int { (marks.filter { $0.kind == .number }.map(\.number).max() ?? 0) + 1 }

    private mutating func remember() {
        past.append(marks)
        if past.count > 100 { past.removeFirst() }
        future = []
    }
    mutating func add(_ mark: Mark) {
        guard !mark.isTooSmall else { return }
        remember()
        marks.append(mark)
    }
    /// Puts a changed mark in the place of the old one. An emptied text disappears.
    mutating func replace(_ mark: Mark) {
        guard let index = marks.firstIndex(where: { $0.id == mark.id }), marks[index] != mark else { return }
        remember()
        if mark.isTooSmall { marks.remove(at: index) } else { marks[index] = mark }
    }
    mutating func remove(_ id: UUID) {
        guard marks.contains(where: { $0.id == id }) else { return }
        remember()
        marks.removeAll { $0.id == id }
    }
    mutating func undo() {
        guard let last = past.popLast() else { return }
        future.append(marks)
        marks = last
    }
    mutating func redo() {
        guard let next = future.popLast() else { return }
        past.append(marks)
        marks = next
    }
    /// The mark on top at this place.
    func mark(at point: CGPoint) -> Mark? { marks.last { $0.contains(point) } }
}

/// Where a corner or an edge of the chosen area can be taken.
enum Grip: CaseIterable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    private var sides: (x: CGFloat, y: CGFloat) {
        switch self {
        case .topLeft: (0, 0)
        case .top: (0.5, 0)
        case .topRight: (1, 0)
        case .right: (1, 0.5)
        case .bottomRight: (1, 1)
        case .bottom: (0.5, 1)
        case .bottomLeft: (0, 1)
        case .left: (0, 0.5)
        }
    }
    func place(on area: CGRect) -> CGPoint { CGPoint(x: area.minX + area.width * sides.x, y: area.minY + area.height * sides.y) }

    static func at(_ point: CGPoint, on area: CGRect) -> Grip? {
        allCases.min { distance($0, point, area) < distance($1, point, area) }.flatMap { distance($0, point, area) <= 11 ? $0 : nil }
    }
    private static func distance(_ grip: Grip, _ point: CGPoint, _ area: CGRect) -> CGFloat {
        let place = grip.place(on: area)
        return hypot(place.x - point.x, place.y - point.y)
    }

    /// The area after this side was taken to a point. Pulled over the other side, it turns around.
    func pull(_ area: CGRect, to point: CGPoint, in bounds: CGRect) -> CGRect {
        let p = CGPoint(x: min(max(point.x, bounds.minX), bounds.maxX), y: min(max(point.y, bounds.minY), bounds.maxY))
        let x = sides.x == 0.5 ? (area.minX, area.maxX) : (p.x, sides.x == 0 ? area.maxX : area.minX)
        let y = sides.y == 0.5 ? (area.minY, area.maxY) : (p.y, sides.y == 0 ? area.maxY : area.minY)
        return CGRect(x: min(x.0, x.1), y: min(y.0, y.1), width: abs(x.0 - x.1), height: abs(y.0 - y.1))
    }
}

/// Which part of the screen is meant.
enum Area {
    /// Between two points, inside of the bounds. A square is as big as the longer side.
    static func between(_ a: CGPoint, _ b: CGPoint, square: Bool = false, in bounds: CGRect) -> CGRect {
        var end = b
        if square {
            let side = max(abs(b.x - a.x), abs(b.y - a.y))
            end = CGPoint(x: a.x + (b.x < a.x ? -side : side), y: a.y + (b.y < a.y ? -side : side))
        }
        return CGRect(x: min(a.x, end.x), y: min(a.y, end.y), width: abs(a.x - end.x), height: abs(a.y - end.y)).intersection(bounds)
    }
    /// Whole pixels, so that nothing gets blurred.
    static func snapped(_ area: CGRect, scale: CGFloat) -> CGRect {
        let a = CGPoint(x: (area.minX * scale).rounded() / scale, y: (area.minY * scale).rounded() / scale)
        return CGRect(x: a.x, y: a.y, width: max(1, ((area.maxX - a.x) * scale).rounded()) / scale, height: max(1, ((area.maxY - a.y) * scale).rounded()) / scale)
    }
    static func moved(_ area: CGRect, by step: CGSize, in bounds: CGRect) -> CGRect {
        CGRect(x: min(max(area.minX + step.width, bounds.minX), bounds.maxX - area.width),
               y: min(max(area.minY + step.height, bounds.minY), bounds.maxY - area.height), width: area.width, height: area.height)
    }
    /// The tools stand below the area, above it if there is no room, and inside if there is none at all.
    static func tools(_ size: CGSize, for area: CGRect, in bounds: CGRect, top: CGFloat) -> CGPoint {
        let gap: CGFloat = 12, x = min(max(area.midX - size.width / 2, bounds.minX + 8), max(bounds.minX + 8, bounds.maxX - size.width - 8))
        if area.maxY + gap + size.height <= bounds.maxY - 8 { return CGPoint(x: x, y: area.maxY + gap) }
        if area.minY - gap - size.height >= bounds.minY + top { return CGPoint(x: x, y: area.minY - gap - size.height) }
        return CGPoint(x: x, y: min(area.maxY, bounds.maxY) - size.height - gap)
    }
}

/// Draws marks in the same way on the screen and into the finished picture, always above the picture itself.
/// The context has its origin in the upper left corner and counts in points.
enum MarkPainter {
    /// A picture and the place on the screen that it covers.
    struct Source {
        let image: CGImage, frame: CGRect
        /// Pixels in a point.
        var scale: CGFloat { CGFloat(image.width) / max(1, frame.width) }

        func crop(_ area: CGRect) -> CGImage? {
            let part = CGRect(x: ((area.minX - frame.minX) * scale).rounded(), y: ((area.minY - frame.minY) * scale).rounded(),
                              width: (area.width * scale).rounded(), height: (area.height * scale).rounded())
            return image.cropping(to: part)
        }
    }

    static func words(_ mark: Mark) -> NSAttributedString {
        NSAttributedString(string: mark.text.isEmpty ? " " : mark.text, attributes: [.font: mark.font, .foregroundColor: mark.ink.color])
    }

    static func draw(_ mark: Mark, in context: CGContext, source: Source?, pixels: CGFloat) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineWidth(mark.line)
        context.setStrokeColor(mark.ink.color.cgColor)
        context.setFillColor(mark.ink.color.cgColor)
        // A little shadow separates the mark from whatever is below it. It knows nothing about the scale of the context.
        if mark.kind != .marker && mark.kind != .blur {
            context.setShadow(offset: .zero, blur: 3.5 * pixels, color: CGColor(gray: mark.ink == .black ? 1 : 0, alpha: 0.42))
        }
        switch mark.kind {
        case .arrow: context.addPath(arrow(from: mark.points[0], to: mark.points[mark.points.count - 1], line: mark.line)); context.fillPath()
        case .line:
            context.move(to: mark.points[0])
            context.addLine(to: mark.points[mark.points.count - 1])
            context.strokePath()
        case .box:
            let round = min(mark.line * 1.4, min(mark.box.width, mark.box.height) / 2)
            context.addPath(CGPath(roundedRect: mark.box, cornerWidth: round, cornerHeight: round, transform: nil))
            context.strokePath()
        case .oval: context.strokeEllipse(in: mark.box)
        case .pen: context.addPath(smooth(mark.points)); context.strokePath()
        case .marker:
            // Like a real one: paper takes the color and letters stay black. The second time is for dark places.
            context.setLineCap(.butt)
            let light = mark.ink.color.blended(withFraction: 0.28, of: .white) ?? mark.ink.color
            for (mode, color) in [(CGBlendMode.multiply, light), (.normal, mark.ink.color.withAlphaComponent(0.15))] {
                context.setBlendMode(mode)
                context.setStrokeColor(color.cgColor)
                context.addPath(smooth(mark.points))
                context.strokePath()
            }
        case .text: draw(words(mark), of: mark, in: context)
        case .number:
            context.fillEllipse(in: mark.frame)
            context.setShadow(offset: .zero, blur: 0, color: nil)
            context.setStrokeColor(mark.ink.contrast.withAlphaComponent(0.9).cgColor)
            context.setLineWidth(max(1.5, mark.badge * 0.06))
            context.strokeEllipse(in: mark.frame.insetBy(dx: mark.badge * 0.03, dy: mark.badge * 0.03))
            let plain = NSFont.systemFont(ofSize: mark.badge * (mark.number > 9 ? 0.46 : 0.56), weight: .bold)
            let font = plain.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 0) } ?? plain
            let digits = NSAttributedString(string: String(mark.number), attributes: [.font: font, .foregroundColor: mark.ink.contrast]), size = digits.size()
            text(digits, at: CGPoint(x: mark.frame.midX - size.width / 2, y: mark.frame.midY - size.height / 2), in: context)
        case .blur:
            guard let source, let squares = mosaic(mark, source) else { return }
            context.clip(to: mark.box)
            context.interpolationQuality = .none
            let rows = CGFloat(squares.height) * mark.line, columns = CGFloat(squares.width) * mark.line
            picture(squares, in: CGRect(x: mark.box.minX, y: mark.box.minY, width: columns, height: rows), of: context)
        }
    }

    /// Letters with an outline, readable on everything.
    private static func draw(_ words: NSAttributedString, of mark: Mark, in context: CGContext) {
        let outline = NSMutableAttributedString(attributedString: words)
        outline.addAttributes([.strokeWidth: 14, .strokeColor: mark.ink.contrast.withAlphaComponent(0.92)], range: NSRange(location: 0, length: words.length))
        text(outline, at: mark.points[0], in: context)
        context.setShadow(offset: .zero, blur: 0, color: nil)
        text(words, at: mark.points[0], in: context)
    }
    private static func text(_ words: NSAttributedString, at point: CGPoint, in context: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        words.draw(at: point)
        NSGraphicsContext.restoreGraphicsState()
    }
    static func picture(_ image: CGImage, in frame: CGRect, of context: CGContext) {
        context.saveGState()
        context.translateBy(x: frame.minX, y: frame.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: frame.size))
        context.restoreGState()
    }

    /// Thin at its end and broad at the head.
    static func arrow(from a: CGPoint, to b: CGPoint, line: CGFloat) -> CGPath {
        let length = max(1, hypot(b.x - a.x, b.y - a.y)), u = CGVector(dx: (b.x - a.x) / length, dy: (b.y - a.y) / length)
        let head = min(length * 0.72, line * 4 + 5), wide = head * 0.5, neck = min(wide * 0.62, line * 0.72 + 0.6), tail = neck * 0.42
        func at(_ way: CGFloat, _ side: CGFloat) -> CGPoint { CGPoint(x: a.x + u.dx * way - u.dy * side, y: a.y + u.dy * way + u.dx * side) }
        let path = CGMutablePath()
        path.move(to: at(0, tail))
        path.addLine(to: at(length - head * 0.84, neck))
        path.addLine(to: at(length - head, wide))
        path.addLine(to: b)
        path.addLine(to: at(length - head, -wide))
        path.addLine(to: at(length - head * 0.84, -neck))
        path.addLine(to: at(0, -tail))
        path.closeSubpath()
        // Round corners look friendlier than sharp ones.
        return path.union(path.copy(strokingWithWidth: line * 0.34, lineCap: .round, lineJoin: .round, miterLimit: 2))
    }

    /// A curve through the middle between the points, because a mouse draws corners.
    private static func smooth(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 2 else { points.dropFirst().forEach { path.addLine(to: $0) }; return path }
        for (a, b) in zip(points.dropFirst(), points.dropFirst(2)) {
            path.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
        }
        path.addLine(to: points[points.count - 1])
        return path
    }

    /// One color for every square, the real average of what is there. It is changed a little by chance, so that nobody can calculate the text below.
    static func mosaic(_ mark: Mark, _ source: Source) -> CGImage? {
        let columns = Int((mark.box.width / mark.line).rounded(.up)), rows = Int((mark.box.height / mark.line).rounded(.up)), fine = 8
        let whole = CGRect(x: mark.box.minX, y: mark.box.minY, width: CGFloat(columns) * mark.line, height: CGFloat(rows) * mark.line), area = whole.intersection(source.frame)
        func paper(_ width: Int, _ height: Int) -> CGContext? {
            CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        guard columns > 0, rows > 0, !area.isEmpty, let part = source.crop(area), let big = paper(columns * fine, rows * fine), let small = paper(columns, rows),
              let from = big.data?.assumingMemoryBound(to: UInt8.self), let to = small.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let step = CGFloat(fine) / mark.line
        big.interpolationQuality = .medium
        big.draw(part, in: CGRect(x: (area.minX - whole.minX) * step, y: (whole.maxY - area.maxY) * step, width: area.width * step, height: area.height * step))
        // The same mark always looks the same, on the screen and in the file.
        var seed = withUnsafeBytes(of: mark.id.uuid) { $0.reduce(UInt64(5381)) { $0 &* 33 &+ UInt64($1) } }
        for row in 0 ..< rows {
            for column in 0 ..< columns {
                var sum = (0, 0, 0, 0)
                for y in row * fine ..< (row + 1) * fine {
                    var place = (y * columns * fine + column * fine) * 4
                    for _ in 0 ..< fine {
                        sum = (sum.0 + Int(from[place]), sum.1 + Int(from[place + 1]), sum.2 + Int(from[place + 2]), sum.3 + Int(from[place + 3]))
                        place += 4
                    }
                }
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let count = fine * fine, shift = Int(seed >> 33 % 25) - 12, alpha = sum.3 / count, place = (row * columns + column) * 4
                for (offset, color) in [sum.0, sum.1, sum.2].enumerated() { to[place + offset] = UInt8(max(0, min(alpha, color / count + shift))) }
                to[place + 3] = UInt8(alpha)
            }
        }
        return small.makeImage()
    }

    /// The finished picture, with every pixel of the display.
    static func render(_ area: CGRect, marks: [Mark], source: Source) -> CGImage? {
        guard let part = source.crop(area.intersection(source.frame)) else { return nil }
        guard marks.contains(where: { $0.reach.intersects(area) }) else { return part }
        let scale = source.scale
        guard let context = CGContext(data: nil, width: part.width, height: part.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
        context.translateBy(x: 0, y: CGFloat(part.height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -area.minX, y: -area.minY)
        for mark in marks { draw(mark, in: context, source: source, pixels: scale) }
        return context.makeImage()
    }
}
