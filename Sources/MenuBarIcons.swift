import AppKit
import ApplicationServices

/// The menu bar icons of other apps. Hiding them needs no permission. Finding out whose they are and
/// opening them from the panel needs Accessibility, which only the user can give in System Settings.
@MainActor
final class MenuBarIcons: ObservableObject {
    struct Icon: Identifiable {
        let id: String
        let name: String
        let image: NSImage
        let pid: pid_t
        let element: AXUIElement?
    }

    @Published private(set) var icons: [Icon] = []
    @Published private(set) var allowed = AXIsProcessTrusted()
    @Published private(set) var revealed = false {
        didSet { bar?.revealed = revealed }
    }
    weak var bar: MenuBar?
    /// Closes the panel, or opens it on this page.
    var close: () -> Void = {}, show: () -> Void = {}
    private var waiting: Task<Void, Never>?
    private var showing: Task<Void, Never>?

    /// Looks through the running apps. Slow apps can't hold up the panel, because this happens in the background.
    func refresh() {
        allowed = AXIsProcessTrusted()
        guard allowed, let bar, let edge = bar.edge else {
            if !icons.isEmpty { icons = [] }
            return
        }
        // While the icons are visible for a moment, the list stays as it is.
        guard !revealed else { return }
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy != .prohibited && $0.processIdentifier != getpid()
        }
        let pids = apps.map(\.processIdentifier)
        Task {
            let found = await Task.detached(priority: .userInitiated) { MenuBarScan.icons(of: pids, before: edge) }.value
            let owners = Dictionary(apps.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
            icons = found.compactMap { item in owners[item.pid].map { Self.icon(item, of: $0, in: found) } }
        }
    }

    private static func icon(_ item: MenuBarScan.Item, of app: NSRunningApplication, in all: [MenuBarScan.Item]) -> Icon {
        let owner = app.localizedName ?? app.bundleIdentifier ?? "?"
        let system = item.identifier.flatMap(MenuBarScan.symbol)
        // An app with several icons needs their own names to tell them apart.
        let several = all.filter { $0.pid == item.pid }.count > 1
        let name = system != nil ? item.label ?? owner : several ? [owner, item.label].compactMap { $0 }.joined(separator: " · ") : owner
        let glyph = system.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }?
            .withSymbolConfiguration(.init(pointSize: 40, weight: .medium).applying(.init(paletteColors: [.white])))
        return Icon(id: "\(item.pid).\(item.index)", name: name, image: glyph ?? app.icon ?? NSImage(), pid: item.pid, element: item.element)
    }

    /// Opens the permission in System Settings and waits until it is given.
    func ask() {
        guard !AXIsProcessTrusted() else { return refresh() }
        close()
        waiting?.cancel()
        waiting = Task {
            // macOS ties the answer to one exact copy of the app. After an update the switch looks on but does
            // nothing, so Notchly first forgets its own old answer.
            await Task.detached { Self.forgetOldAnswer() }.value
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
            for _ in 0 ..< 300 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                if AXIsProcessTrusted() {
                    refresh()
                    return show()
                }
            }
        }
    }

    private nonisolated static func forgetOldAnswer() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", "Accessibility", id]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        if (try? process.run()) != nil { process.waitUntilExit() }
    }

    /// Brings the icons back to the menu bar for a moment.
    func reveal() {
        showing?.cancel()
        guard !revealed else { revealed = false; return }
        revealed = true
        showing = Task {
            try? await Task.sleep(for: .seconds(15))
            if !Task.isCancelled { revealed = false }
        }
    }

    /// Opens the icon's own menu. The menu appears next to the icon, so the icon comes back until it closes.
    func open(_ icon: Icon) {
        guard let element = icon.element else { return }
        showing?.cancel()
        close()
        let hidden = MenuBarScan.position(of: element)
        let moves = bar?.edge != nil && !revealed
        revealed = true
        showing = Task {
            if moves { await Self.settle(element, from: hidden) }
            let before = MenuBarScan.windows(of: icon.pid)
            // The call can last as long as the menu is open.
            Task.detached { MenuBarScan.press(element) }
            try? await Task.sleep(for: .milliseconds(700))
            var quiet = 0
            for _ in 0 ..< 400 where quiet < 3 && !Task.isCancelled {
                quiet = MenuBarScan.windows(of: icon.pid).subtracting(before).isEmpty ? quiet + 1 : 0
                try? await Task.sleep(for: .milliseconds(150))
            }
            if !Task.isCancelled { revealed = false }
        }
    }

    /// Waits until the icon has left its hidden place and stands still.
    private static func settle(_ element: AXUIElement, from hidden: CGPoint?) async {
        var last = hidden
        for _ in 0 ..< 25 {
            try? await Task.sleep(for: .milliseconds(50))
            let now = MenuBarScan.position(of: element)
            if now != hidden, now == last { return }
            last = now
        }
    }

    /// Shows made-up icons in pictures.
    func preview(_ icons: [(name: String, image: NSImage)], allowed: Bool) {
        self.allowed = allowed
        self.icons = icons.map { Icon(id: $0.name, name: $0.name, image: $0.image, pid: 0, element: nil) }
    }
}

/// Reads the menu bar through the accessibility interface. Everything here may run in the background.
enum MenuBarScan {
    struct Item: @unchecked Sendable {
        let pid: pid_t
        let index: Int
        let x: CGFloat
        let label: String?
        let identifier: String?
        let element: AXUIElement
    }

    /// The icons to the left of `edge`, in the order of the menu bar.
    static func icons(of pids: [pid_t], before edge: CGFloat) -> [Item] {
        let lock = NSLock()
        var found: [Item] = []
        DispatchQueue.concurrentPerform(iterations: pids.count) { number in
            let items = icons(of: pids[number]).filter { $0.x < edge }
            lock.withLock { found += items }
        }
        return found.sorted { ($0.x, $0.pid, $0.index) < ($1.x, $1.pid, $1.index) }
    }

    static func icons(of pid: pid_t) -> [Item] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        guard let bar: AXUIElement = value("AXExtrasMenuBar", of: app),
              let children: [AXUIElement] = value(kAXChildrenAttribute, of: bar) else { return [] }
        return children.enumerated().compactMap { index, child in
            guard let place = position(of: child) else { return nil }
            let label = [kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute].lazy
                .compactMap { value($0, of: child) as String? }.first { !$0.isEmpty }
            return Item(pid: pid, index: index, x: place.x, label: label, identifier: value(kAXIdentifierAttribute, of: child), element: child)
        }
    }

    static func value<T>(_ name: String, of element: AXUIElement) -> T? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result as? T
    }

    static func position(of element: AXUIElement) -> CGPoint? {
        guard let raw: AXValue = value(kAXPositionAttribute, of: element) else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(raw, .cgPoint, &point) ? point : nil
    }

    static func press(_ element: AXUIElement) {
        let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
        if result == .actionUnsupported { AXUIElementPerformAction(element, kAXShowMenuAction as CFString) }
    }

    /// Open menus and popovers of an app. Its normal windows stay out, because they don't close with a click elsewhere.
    static func windows(of pid: pid_t) -> Set<Int> {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(list.filter { $0[kCGWindowOwnerPID as String] as? pid_t == pid && ($0[kCGWindowLayer as String] as? Int ?? 0) > 0 }
            .compactMap { $0[kCGWindowNumber as String] as? Int })
    }

    /// macOS keeps its own icons in one process without a useful picture.
    static func symbol(_ identifier: String) -> String? {
        guard identifier.hasPrefix("com.apple.menuextra.") else { return nil }
        let name = identifier.lowercased()
        let known = [("wifi", "wifi"), ("bluetooth", "wave.3.right"), ("sound", "speaker.wave.2.fill"), ("volume", "speaker.wave.2.fill"),
                     ("battery", "battery.75percent"), ("focus", "moon.fill"), ("airdrop", "dot.radiowaves.left.and.right"),
                     ("display", "display"), ("now-playing", "play.circle.fill"), ("mirroring", "rectangle.on.rectangle"),
                     ("siri", "waveform.circle.fill"), ("textinput", "keyboard"), ("spotlight", "magnifyingglass"), ("user", "person.fill")]
        return known.first { name.contains($0.0) }?.1 ?? "switch.2"
    }
}
