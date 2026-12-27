import AppKit
import Combine
import SwiftUI

/// A clear host lets Awake draw the same single layer of glass as the notch.
@MainActor
final class AwakeWindow {
    private lazy var panel = DockPanel(input: true, raised: true)
    private var monitors: [Any] = []
    private var changes: AnyCancellable?
    private(set) var isShown = false

    private static func bar(on screen: NSScreen) -> CGRect {
        let bounds = screen.frame
        let height = max(screen.safeAreaInsets.top, bounds.maxY - screen.visibleFrame.maxY, NSStatusBar.system.thickness)
        return CGRect(x: bounds.minX, y: bounds.maxY - height, width: bounds.width, height: height)
    }

    func show(hub: Hub, menuBar: MenuBar, click: CGPoint?, more: @escaping () -> Void) {
        guard !isShown else { return }
        // A status item can be mirrored on another display, or have no local window at all.
        let mark = menuBar.awakeAnchor
        let clicked = click.flatMap { point in NSScreen.screens.first { $0.frame.contains(point) } }
        let marked = mark.flatMap { rect in NSScreen.screens.first { Self.bar(on: $0).intersects(rect) } }
        guard let screen = clicked ?? marked ?? NSScreen.main ?? NSScreen.notchlyDisplay else { return }
        let bar = Self.bar(on: screen)
        let anchor = mark.flatMap { rect -> CGFloat? in
            guard bar.intersects(rect) else { return nil }
            if let click, abs(click.x - rect.midX) > MenuBarLayout.mark { return nil }
            return rect.midX
        }
        let center = anchor ?? click?.x ?? bar.midX
        let size = AwakePanel.size
        let scale = min(hub.options.appearance.scale, bar.width / size.width, (bar.minY - screen.frame.minY) / size.height)
        let width = (size.width * scale).rounded(), height = (size.height * scale).rounded()
        let left = max(bar.minX, min(bar.maxX - width, (center - width / 2).rounded()))
        let frame = CGRect(x: left, y: bar.minY - height, width: width, height: height)

        isShown = true
        NotificationCenter.default.post(name: .init("NotchlyHold"), object: true)
        panel.escape = { [weak self] in self?.close() }
        panel.appearance = NSAppearance(named: .darkAqua)
        // WindowsBehind needs an on-screen window number. Order the empty, transparent
        // panel first so the glass has the correct shade on its first visible frame.
        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
        var overWindow = false
        if LiquidGlass.available, let top = NSScreen.screens.first?.frame.maxY {
            let area = CGRect(x: left, y: top - frame.maxY + height * 0.45, width: width, height: height * 0.55)
            overWindow = WindowsBehind.cover(area, frames: WindowsBehind.frames(below: panel.windowNumber))
        }
        let view = AwakePanel(hub: hub, quick: hub.quick, more: more, close: { [weak self] in self?.close() },
                              overWindow: overWindow)
            .scaleEffect(scale, anchor: .top)
            .frame(width: width, height: height, alignment: .top)
        panel.present(view, at: frame)
        panel.makeKey()
        let trigger = click.map { point in
            CGRect(x: point.x - MenuBarLayout.mark, y: bar.minY, width: 2 * MenuBarLayout.mark, height: bar.height)
        }
        watch(menuBar: menuBar, trigger: trigger)
    }

    private func watch(menuBar: MenuBar, trigger: CGRect?) {
        let workspace = NSWorkspace.shared.notificationCenter
        changes = NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .merge(with: workspace.publisher(for: NSWorkspace.activeSpaceDidChangeNotification),
                   workspace.publisher(for: NSWorkspace.screensDidSleepNotification),
                   workspace.publisher(for: NSWorkspace.sessionDidResignActiveNotification))
            .sink { [weak self] _ in self?.close() }

        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let outside: (NSEvent) -> Void = { [weak self] event in
            guard NSApp.modalWindow == nil else { return }
            // The status button toggles on mouse-up. Closing it on mouse-down would reopen it.
            if event.type == .rightMouseDown, !event.modifierFlags.contains(.control) {
                let point = NSEvent.mouseLocation
                if let button = menuBar.item?.button, let window = button.window, event.window === window {
                    if menuBar.target(at: event.locationInWindow) == .panel { return }
                } else if menuBar.awakeAnchor?.insetBy(dx: -5, dy: -4).contains(point) == true || trigger?.contains(point) == true {
                    return
                }
            }
            self?.close()
        }
        if let token = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: outside) { monitors.append(token) }
        if let token = NSEvent.addLocalMonitorForEvents(matching: clicks.union(.keyDown), handler: { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                guard event.window === panel || panel.isKeyWindow else { return event }
                let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
                if event.keyCode == 53 || (flags == .command && event.characters(byApplyingModifiers: .command) == "w") {
                    close()
                    return nil
                }
            } else if event.window !== panel, event.window?.parent !== panel {
                outside(event)
            }
            return event
        }) { monitors.append(token) }
    }

    func close() {
        guard isShown else { return }
        isShown = false
        changes = nil
        for token in monitors { NSEvent.removeMonitor(token) }
        monitors.removeAll()
        panel.clear()
        NotificationCenter.default.post(name: .init("NotchlyHold"), object: false)
    }
}
