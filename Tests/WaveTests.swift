import AppKit

@main struct WaveTests {
    static func main() {
        for style in MediaOptions.Wave.allCases {
            precondition(style.colors.count == 3)
            for secondary in style == .ribbon ? [false, true] : [false] {
                var elements: [CGPathElementType] = []
                for frame in 0...96 {
                    let path = style.path(turn: Double(frame) / 96, secondary: secondary)
                    let box = path.boundingBoxOfPath
                    let padding: CGFloat = style == .ribbon ? 1.075 : 0
                    precondition(CGRect(x: 0, y: 0, width: 24, height: 18).contains(box.insetBy(dx: -padding, dy: -padding)))
                    var types: [CGPathElementType] = []
                    path.applyWithBlock { element in types.append(element.pointee.type) }
                    if frame == 0 { elements = types }
                    precondition(!types.isEmpty && types == elements, "Incompatible keyframes")
                    if frame == 96 {
                        let first = style.path(turn: 0, secondary: secondary).boundingBoxOfPath
                        precondition(abs(box.minY - first.minY) + abs(box.maxY - first.maxY) < 0.00001)
                    }
                }
            }
        }
        print("WaveTests passed")
    }
}
