import AppKit

@main
struct AwakeMarkTests {
    /// Draw into a padded alpha plane to catch spill onto the arrow or processor meter.
    private static func pixels(_ mark: AwakeMark, _ state: AwakeMark.State, scale: Int) -> [UInt8] {
        let side = Int(MenuBarLayout.mark) * scale
        let width = side + 8
        var bytes = [UInt8](repeating: 0, count: width * width)
        bytes.withUnsafeMutableBytes { data in
            let context = CGContext(data: data.baseAddress, width: width, height: width, bitsPerComponent: 8,
                                    bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            let area = CGRect(x: 4, y: 4, width: side, height: side)
            mark.draw(in: area, context: context, state: state, color: CGColor(gray: 1, alpha: 1))
        }
        precondition(bytes.contains { $0 > 180 })
        for (i, value) in bytes.enumerated() where value > 0 {
            precondition((4..<4 + side).contains(i % width) && (4..<4 + side).contains(i / width))
        }
        return bytes
    }

    static func main() {
        let idle = AwakeMark.State(), on = AwakeMark.State(active: true)
        let half = AwakeMark.State(active: true, remainingFraction: 0.5)
        precondition(AwakeMark.allCases.count == 6)
        precondition(AwakeMark(rawValue: "camera.viewfinder") == nil)
        precondition(AwakeMark.State(active: false, remainingFraction: 0.5) == idle)
        precondition(AwakeMark.State(active: true, remainingFraction: .nan) == on)
        precondition(AwakeMark.State(active: true, remainingFraction: 1.1) == on)
        precondition(half.percent == 50)
        for scale in [1, 2] {
            var variants = Set<[UInt8]>()
            for mark in AwakeMark.allCases {
                precondition(mark.rawValue.utf8.count <= 96 && AwakeMark(rawValue: mark.rawValue) == mark)
                let preview = mark.preview(half)
                precondition(preview.isTemplate && preview.accessibilityDescription == mark.title)
                let off = pixels(mark, idle, scale: scale)
                let active = pixels(mark, on, scale: scale)
                precondition(variants.insert(off).inserted && variants.insert(active).inserted)
                // The open eye includes both its pupil and its outline.
                if mark == .eye { precondition(active.filter { $0 > 100 }.count > 60 * scale * scale) }
                let timed = pixels(mark, half, scale: scale)
                precondition((timed != active) == (mark == .orbit))
                precondition(timed != off)
            }
        }
        print("Six adaptive menu marks, idle and active variants, bounded 1× / 2× rendering and timer arc passed")
    }
}
