import AppKit

/// Only the running bundle can ask for its own access. A copy can have a different
/// name in Finder, even when every copy has the same bundle identifier.
struct AccessibilityApp {
    let url: URL
    let defaults: UserDefaults
    var replacing: String?
    private static let key = "accessibility.lastAllowedName"

    var name: String { url.lastPathComponent }
    // macOS doesn't disclose the contents of the permission list to us.
    // Prefer a confirmed name to the copy that was open at launch.
    var previousName: String { defaults.string(forKey: Self.key) ?? replacing ?? "Notchly" }

    func rememberIfAllowed(_ allowed: Bool) {
        if allowed && defaults.string(forKey: Self.key) != name { defaults.set(name, forKey: Self.key) }
    }

    @MainActor
    func dragItem(at point: CGPoint, icon: NSImage) -> NSDraggingItem {
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(CGRect(x: point.x - 24, y: point.y - 24, width: 48, height: 48), contents: icon)
        return item
    }

    /// Prefer a free side of the Settings window. When both sides are narrow,
    /// overlap the sidebar and keep the permission list and its buttons clear.
    static func origin(size: CGSize, screen: CGRect, settings: CGRect?) -> CGPoint {
        let area = screen.insetBy(dx: 12, dy: 12)
        var x = area.minX, top = area.maxY
        if let settings {
            top = settings.maxY
            let left = settings.minX - size.width - 12, right = settings.maxX + 12
            x = left < area.minX && right + size.width <= area.maxX ? right : left
        }
        return CGPoint(x: max(area.minX, min(area.maxX - size.width, x)),
                       y: max(area.minY, min(top, area.maxY) - size.height))
    }
}

/// Use AppKit's file pasteboard, like dragging an application out of Finder.
/// The panel must accept the first mouse down while System Settings is active.
final class AccessibilityDragView: NSView, NSDraggingSource {
    var app: AccessibilityApp?
    private var start: CGPoint?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) { start = event.locationInWindow }
    override func mouseUp(with event: NSEvent) { start = nil }

    override func mouseDragged(with event: NSEvent) {
        let point = event.locationInWindow
        guard let app, let start, hypot(point.x - start.x, point.y - start.y) >= 3 else { return }
        self.start = nil
        let item = app.dragItem(at: convert(point, from: nil), icon: NSWorkspace.shared.icon(forFile: app.url.path))
        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link, .generic] : []
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
}
