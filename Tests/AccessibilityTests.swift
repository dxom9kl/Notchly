import AppKit

@main
struct AccessibilityTests {
    @MainActor static func main() {
        let suite = "Notchly.AccessTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = AccessibilityApp(url: URL(fileURLWithPath: "/Applications/Notchly PR 12.app"), defaults: defaults)
        var app = AccessibilityApp(url: URL(fileURLWithPath: "/Applications/Notchly Тест №2.app", isDirectory: true),
                                   defaults: defaults)
        precondition(app.previousName == "Notchly")
        app.replacing = "Notchly Beta.app"
        precondition(app.previousName == "Notchly Beta.app")
        old.rememberIfAllowed(true)
        app.rememberIfAllowed(false)
        precondition(app.previousName == "Notchly PR 12.app" && app.name == "Notchly Тест №2.app")

        // A drop target reads the actual file URL, even with spaces and non-ASCII names.
        let item = app.dragItem(at: .init(x: 70, y: 30), icon: NSImage(size: .init(width: 48, height: 48)))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let writer = item.item as! NSPasteboardWriting
        precondition(board.writeObjects([writer]))
        precondition(board.types?.contains(.fileURL) == true)
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        precondition(urls?.map(\.path) == [app.url.path])
        precondition(item.draggingFrame.midX == 70 && item.draggingFrame.midY == 30)
        app.rememberIfAllowed(true)
        precondition(app.previousName == app.name)

        let size = CGSize(width: 336, height: 290)
        let main = CGRect(x: 0, y: 30, width: 1440, height: 860)
        func frame(_ window: CGRect?, on screen: CGRect = main) -> CGRect {
            let origin = AccessibilityApp.origin(size: size, screen: screen, settings: window)
            let panel = CGRect(origin: origin, size: size)
            precondition(screen.contains(panel))
            return panel
        }
        let left = CGRect(x: 25, y: 50, width: 710, height: 640)
        let right = left.offsetBy(dx: 630, dy: 0)
        precondition(frame(left).minX > left.maxX && frame(right).maxX < right.minX)
        let narrow = CGRect(x: 0, y: 100, width: 1024, height: 700)
        let middle = CGRect(x: 152, y: 160, width: 720, height: 595)
        precondition(frame(middle, on: narrow).maxX < middle.minX + 200)
        let other = main.offsetBy(dx: -1440, dy: -420)
        precondition(frame(left.offsetBy(dx: -1440, dy: -420), on: other).maxX < 0)
        precondition(frame(nil).maxY < main.maxY)
        print("PASS — Accessibility app identity, file drag, Settings window placement and secondary displays")
    }
}
