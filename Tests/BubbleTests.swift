import AppKit

@main
struct BubbleTests {
    @MainActor static func main() throws {
        // A mouse that swings to both sides. The places come at 120 Hz with a little noise.
        func swing(_ width: CGFloat, _ hertz: Double, _ seconds: Double, angle: Double = 0, drift: CGFloat = 0, start: Double = 0) -> [(CGPoint, TimeInterval)] {
            stride(from: 0, to: seconds, by: 1 / 120).map { t in
                let way = width / 2 * sin(2 * .pi * hertz * t) + drift * t + CGFloat((Int(t * 1000) * 7919) % 3) - 1
                return (CGPoint(x: 500 + way * cos(angle), y: 400 + way * sin(angle)), start + t)
            }
        }
        func shakes(_ strength: PanelOptions.Bubble.Shake, _ way: [(CGPoint, TimeInterval)]) -> Int {
            var detector = ShakeDetector(strength)
            return way.filter { detector.add($0.0, at: $0.1) }.count
        }
        // Quick shakes in every direction, also while the mouse travels.
        for angle in [0, 0.4, .pi / 2, 2.5] {
            for hertz in [3.0, 5, 7] {
                precondition(shakes(.normal, swing(120, hertz, 1.2, angle: angle)) >= 1, "\(hertz) Hz at \(angle)")
                precondition(shakes(.normal, swing(120, hertz, 1.2, angle: angle, drift: 150)) >= 1)
            }
        }
        // It takes less than a second.
        var detector = ShakeDetector()
        let first = swing(110, 4.5, 2).first { detector.add($0.0, at: $0.1) }!.1
        precondition(first < 0.75, "\(first)")
        // Ordinary drags: a straight way, a slow search, a trembling hand, a curve with two corrections.
        precondition(shakes(.normal, swing(0, 1, 2, drift: 900)) == 0)
        precondition(shakes(.light, swing(300, 0.7, 4)) == 0)
        precondition(shakes(.light, swing(9, 8, 3)) == 0)
        let corrections = swing(160, 1.2, 0.9) + [(CGPoint(x: 700, y: 420), 1), (CGPoint(x: 660, y: 410), 1.3), (CGPoint(x: 720, y: 400), 1.6)]
        precondition(shakes(.normal, corrections) == 0)
        // The strengths differ.
        let small = swing(38, 5, 1.5), wide = swing(200, 5, 1.5)
        precondition(shakes(.light, small) > 0 && shakes(.strong, small) == 0 && shakes(.strong, wide) > 0)
        // One shake is one signal, a long one repeats it.
        precondition(shakes(.normal, swing(120, 5, 0.62)) == 1 && shakes(.normal, swing(120, 5, 3)) >= 2)

        // Only drags with files count.
        let board = NSPasteboard(name: .init("NotchlyTests." + UUID().uuidString))
        defer { board.releaseGlobally() }
        let watcher = DragWatcher(board: board)
        var shaken = 0, ended = 0
        watcher.shaken = { _ in shaken += 1 }
        watcher.ended = { ended += 1 }
        var clock = 100.0
        func drag(_ fill: () -> Void) {
            watcher.follow(.leftMouseDown, .zero, at: clock)
            fill()
            for (point, time) in swing(120, 5, 0.62, start: clock + 0.1) { watcher.follow(.leftMouseDragged, point, at: time) }
            clock += 1
        }
        drag {}
        precondition(shaken == 0 && !watcher.carrying)
        drag { board.clearContents(); board.setString("text", forType: .string) }
        precondition(shaken == 0 && !watcher.carrying)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("a file.txt")
        drag { board.clearContents(); board.writeObjects([file as NSURL]) }
        precondition(shaken == 1 && watcher.carrying && ended == 0)
        watcher.follow(.leftMouseUp, .zero, at: clock)
        precondition(ended == 1 && !watcher.carrying)
        // The files of an old drag stay on the pasteboard, a moved window doesn't count as a new one.
        drag {}
        precondition(shaken == 1)
        drag { board.clearContents(); board.setData(Data([1]), forType: .png) }
        precondition(shaken == 2)
        watcher.follow(.leftMouseDown, .zero, at: clock)
        precondition(ended == 2)
        print("PASS — shakes in every direction, ordinary drags, strengths, drags with and without files")
    }
}
