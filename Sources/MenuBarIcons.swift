import AppKit
import ApplicationServices

/// The hidden menu bar icons. Hiding them needs no permission. Finding out whose they are and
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

    /// Nil until Notchly has looked for them.
    @Published private(set) var icons: [Icon]?
    @Published private(set) var allowed = AXIsProcessTrusted()
    @Published private(set) var revealed = false {
        didSet { bar?.revealed = revealed }
    }
    weak var bar: MenuBar?
    /// Closes the panel, or opens it on this page.
    var close: () -> Void = {}, show: () -> Void = {}
    private var waiting: Task<Void, Never>?
    private var showing: Task<Void, Never>?
    private var looking: Task<Void, Never>?
    private var pictures: [Source: NSImage] = [:]

    /// Where the picture of an icon comes from.
    private enum Source: Hashable {
        case system(SystemIcon), app(String)
        func picture() -> NSImage {
            switch self {
            case .system(let icon): icon.image()
            case .app(let path): AppCatalog.picture(path)
            }
        }
    }

    /// Looks through the running apps. Slow apps can't hold up the panel, because this happens in the background.
    func refresh() {
        allowed = AXIsProcessTrusted()
        looking?.cancel()
        guard allowed, let bar, bar.hides else {
            if icons != nil { icons = nil }
            return
        }
        // While the icons are visible for a moment, the list stays as it is.
        guard !revealed else { return }
        looking = Task {
            guard let edge = await Self.edge(of: bar) else { return }
            let apps = NSWorkspace.shared.runningApplications.filter {
                $0.activationPolicy != .prohibited && $0.processIdentifier != getpid()
            }
            let pids = apps.map(\.processIdentifier)
            let found = await Task.detached(priority: .userInitiated) { MenuBarScan.icons(of: pids, before: edge) }.value
            let owners = Dictionary(apps.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
            let list = found.compactMap { item in owners[item.pid].map { (item: item, app: $0, source: Self.source(item, of: $0)) } }
            let missing = Set(list.compactMap(\.source)).filter { pictures[$0] == nil }
            let drawn = await Task.detached(priority: .userInitiated) { missing.map { ($0, $0.picture()) } }.value
            guard !Task.isCancelled else { return }
            pictures.merge(drawn) { _, new in new }
            icons = list.map { item, app, source in
                Icon(id: "\(item.pid).\(item.index)", name: Self.name(item, of: app, in: found),
                     image: source.flatMap { pictures[$0] } ?? app.icon ?? NSImage(), pid: item.pid, element: item.element)
            }
        }
    }

    /// The line on the left of which the icons are, once they have stopped moving.
    private static func edge(of bar: MenuBar) async -> CGFloat? {
        var last: CGFloat?
        for _ in 0 ..< 40 {
            let edge = bar.edge
            if edge != nil, edge == last { return edge }
            last = edge
            try? await Task.sleep(for: .milliseconds(50))
        }
        return last
    }

    private static func source(_ item: MenuBarScan.Item, of app: NSRunningApplication) -> Source? {
        SystemIcon(owner: app.bundleIdentifier, identifier: item.identifier, label: item.label).map(Source.system)
            ?? app.bundleURL.map { .app($0.path) }
    }

    private static func name(_ item: MenuBarScan.Item, of app: NSRunningApplication, in all: [MenuBarScan.Item]) -> String {
        let owner = app.localizedName ?? app.bundleIdentifier ?? "?"
        if SystemIcon(owner: app.bundleIdentifier, identifier: item.identifier, label: item.label) != nil { return item.label ?? owner }
        // An app with several icons needs their own names to tell them apart.
        return all.filter { $0.pid == item.pid }.count > 1 ? [owner, item.label].compactMap { $0 }.joined(separator: " · ") : owner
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
            try? await Task.sleep(for: .seconds(30))
            if !Task.isCancelled { revealed = false }
        }
    }

    /// Opens the icon's own menu. The menu appears next to the icon, so the icon comes back until it closes.
    func open(_ icon: Icon) {
        guard let element = icon.element else { return }
        showing?.cancel()
        close()
        let hidden = MenuBarScan.position(of: element)
        let moves = bar?.hides == true && !revealed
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
}
