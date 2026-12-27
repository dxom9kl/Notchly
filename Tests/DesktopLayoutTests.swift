import Foundation
import CoreGraphics

@main struct DesktopLayoutTests {
    static func main() throws {
        let area = CGRect(x: -1600, y: -460, width: 1600, height: 900)
        let narrow = CGRect(x: 0, y: 0, width: 450, height: 280)
        let profile = UUID()
        var first = DesktopPin(entry: .widget(.github), profile: profile, display: "external")
        let corner = first.frame(in: area)
        precondition(corner.minX == area.minX + 16 && corner.maxY == area.maxY - 16)
        first.place(origin: CGPoint(x: -1241, y: -97), in: area)
        let moved = first.frame(in: area)
        precondition(moved.origin == CGPoint(x: -1241, y: -97))
        precondition(narrow.contains(first.frame(in: narrow)))
        precondition(first.frame(in: area) == moved)
        first.place(origin: CGPoint(x: 200, y: -600), in: area)
        first.scale = 2
        let bottom = first.frame(in: narrow)
        precondition(narrow.contains(bottom) && bottom.minY == 16 && bottom.maxX == narrow.maxX - 16)
        precondition(DesktopPin.clamped(.nan) == 1 && DesktopPin.clamped(-3) == 0.65)

        // Pins on a screen to the left must not create invalid candidate
        // columns on this screen, where clamping them would overlap a tile.
        var right = DesktopPin(entry: .widget(.dial), profile: profile, display: "main")
        let initial = right.frame(in: narrow)
        right.arrange(in: narrow, avoiding: [initial, initial.offsetBy(dx: -800, dy: 0)])
        precondition(!right.frame(in: narrow).intersects(initial))

        var frames = [CGRect]()
        for widget in [DockWidget.github, .dial, .limits, .calendar, .battery, .seconds, .network] {
            var pin = DesktopPin(entry: .widget(widget), profile: profile, display: "external")
            pin.arrange(in: area, avoiding: frames)
            let frame = pin.frame(in: area)
            precondition(area.contains(frame) && !frames.contains(where: { $0.intersects(frame) }))
            frames.append(frame)
        }
        let invalid = DesktopPin(entry: .app("/Applications/Example.app"), profile: profile, display: "main")
        let copy = DesktopPin(entry: first.entry, profile: profile, display: "main")
        let encoded = try JSONEncoder().encode([first, invalid, first, copy])
        precondition(DesktopPin.restored(encoded) == [first])
        precondition(DesktopPin.restored(Data()).isEmpty)
    }
}
