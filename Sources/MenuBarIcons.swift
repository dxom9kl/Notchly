import AppKit
import ApplicationServices
import Combine
import UniformTypeIdentifiers

/// The hidden menu bar icons. Hiding them needs no permission. Finding out whose they are and
/// opening them from the panel needs Accessibility, which only the user can give in System Settings.
@MainActor
final class MenuBarIcons: ObservableObject {
    struct Icon: Identifiable {
        let id: String
        let key: String
        let name: String
        let image: NSImage
        let target: IconTarget
        let pid: pid_t
        let element: AXUIElement?
    }

    /// Nil until Notchly has looked for them.
    @Published private(set) var icons: [Icon]?
    @Published private(set) var allowed = AXIsProcessTrusted()
    @Published private var pins: MenuBarPins
    @Published private(set) var apps: [Icon] = []
    private var catalogObservation: AnyCancellable?
    private var activation: AnyCancellable?
    @Published private(set) var missingDivider = false
    @Published private(set) var revealed = false {
        didSet {
            guard oldValue != revealed else { return }
            bar?.revealed = revealed
            // The order may have changed while the originals were visible.
            if revealed { looking?.cancel() } else { refresh() }
        }
    }
    weak var bar: MenuBar?
    /// Closes the panel, opens it on this page or on the page of the player.
    var close: () -> Void = {}, show: () -> Void = {}, showMusic: () -> Void = {}
    private var waiting: Task<Void, Never>?
    private var requestedAccess = false
    private var showing: Task<Void, Never>?
    private var looking: Task<Void, Never>?
    private var changes: AnyCancellable?
    private let scanner = Scanner()
    private var pictures: [Source: NSImage] = [:]
    /// Apps that turned out to have no window of their own.
    private var onlyIcons: Set<String> = []

    init(defaults: UserDefaults = .standard) {
        pins = MenuBarPins(defaults)
    }

    func attach(_ catalog: AppCatalog) {
        // App shortcuts and the popup work even if macOS has not granted access to native menus.
        catalogObservation = catalog.$entries.combineLatest(catalog.$icons)
            .debounce(for: .milliseconds(120), scheduler: DispatchQueue.main)
            .sink { [weak self] entries, images in
                guard let self else { return }
                let own = Bundle.main.bundlePath
                let fallback = NSWorkspace.shared.icon(for: .application)
                self.apps = entries.compactMap { entry in
                    guard entry.id != own else { return nil }
                    let key = "app:" + entry.id
                    return Icon(id: key, key: key, name: entry.name, image: images[entry.id] ?? fallback,
                                target: .app(entry.id), pid: 0, element: nil)
                }
                self.updatePins()
            }
        let center = NotificationCenter.default
        activation = center.publisher(for: NSApplication.didBecomeActiveNotification)
            .merge(with: center.publisher(for: NSWindow.didBecomeKeyNotification))
            .debounce(for: .milliseconds(160), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.checkAccess() }
    }

    func checkAccess() {
        if AXIsProcessTrusted() != allowed { refresh() }
    }

    var menuItems: [Icon] {
        let hidden = icons ?? []
        let mounted = Set(hidden.compactMap { item -> String? in
            guard case let .app(path) = item.target else { return nil }
            return path
        })
        return hidden + apps.filter { item in
            guard case let .app(path) = item.target else { return false }
            return !mounted.contains(path) || isPinned(item)
        }
    }

    var pinnedIcons: [Icon] {
        pins.selected(from: (icons ?? []) + apps, key: \.key)
    }

    func pinned(_ place: MenuBarPins.Place) -> [Icon] {
        pinnedIcons.filter { pins.place($0.key) == place }
    }

    func place(_ icon: Icon) -> MenuBarPins.Place { pins.place(icon.key) }

    func move(_ icon: Icon, to place: MenuBarPins.Place) {
        pins.move(icon.key, to: place)
        updatePins()
    }

    func shift(_ icon: Icon, by delta: Int) {
        pins.shift(icon.key, by: delta)
        updatePins()
    }

    func isPinned(_ icon: Icon) -> Bool { pins.place(icon.key) != .popup }

    func togglePin(_ icon: Icon) {
        pins.toggle(icon.key)
        updatePins()
    }

    func resetPins() {
        pins.reset()
        updatePins()
    }

    private func updatePins() {
        let chosen = revealed ? [] : pinnedIcons
        bar?.setPins(left: chosen.filter { place($0) == .left }, right: chosen.filter { place($0) == .right }) {
            [weak self] icon in self?.open(icon)
        }
        // Keep shortcuts in sync across launches without polling every running app.
        guard bar?.hides == true else { changes = nil; return }
        guard changes == nil else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        changes = workspace.publisher(for: NSWorkspace.didLaunchApplicationNotification)
            .merge(with: workspace.publisher(for: NSWorkspace.didTerminateApplicationNotification),
                   workspace.publisher(for: NSWorkspace.didWakeNotification),
                   NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification))
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
    }

    func restoreDivider() {
        bar?.restoreDivider()
        if revealed { reveal() } else { refresh() }
    }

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
        let trusted = AXIsProcessTrusted()
        if allowed != trusted { allowed = trusted }
        looking?.cancel()
        if missingDivider { missingDivider = false }
        guard let bar, bar.hides else {
            if self.bar?.hides != true {
                showing?.cancel()
                if revealed { revealed = false; return }
            }
            if icons != nil { icons = nil }
            updatePins()
            return
        }
        // While the icons are visible for a moment, the list stays as it is.
        guard !revealed else { return }
        if !allowed { icons = nil }
        updatePins()
        looking = Task {
            guard let edge = await Self.edge(of: bar) else {
                guard !Task.isCancelled else { return }
                missingDivider = true
                icons = []
                updatePins()
                return
            }
            guard !Task.isCancelled, allowed else { return }
            let apps = NSWorkspace.shared.runningApplications.filter {
                $0.activationPolicy != .prohibited && $0.processIdentifier != getpid()
            }
            let pids = apps.map(\.processIdentifier)
            let found = await scanner.scan(pids, before: edge)
            guard !Task.isCancelled else { return }
            let owners = Dictionary(apps.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
            let list = found.compactMap { item in owners[item.pid].map { (item: item, app: $0, source: Self.source(item, of: $0)) } }
            let sources = Set(list.compactMap(\.source))
            let missing = sources.filter { pictures[$0] == nil }
            let drawn = await Task.detached(priority: .userInitiated) { missing.map { ($0, $0.picture()) } }.value
            guard !Task.isCancelled else { return }
            pictures = pictures.filter { sources.contains($0.key) }
            pictures.merge(drawn) { _, new in new }
            let groups = Dictionary(grouping: found, by: \.pid)
            icons = list.map { item, app, source in
                let siblings = groups[item.pid] ?? []
                let identifier = siblings.filter { $0.identifier == item.identifier }.count > 1 ? nil : item.identifier
                let owner = app.bundleIdentifier ?? app.bundleURL?.path ?? app.localizedName ?? "unknown"
                let key = MenuBarPins.key(owner: owner, identifier: identifier, index: item.index)
                return Icon(id: "\(item.pid).\(item.index)", key: key, name: Self.name(item, of: app, multiple: siblings.count > 1),
                            image: source.flatMap { pictures[$0] } ?? app.icon ?? NSWorkspace.shared.icon(for: .application),
                            target: Self.target(source), pid: item.pid, element: item.element)
            }
            updatePins()
        }
    }

    /// A second refresh cannot fan out more AX calls while the first is still running.
    private actor Scanner {
        func scan(_ pids: [pid_t], before edge: CGFloat) -> [MenuBarScan.Item] {
            Task.isCancelled ? [] : MenuBarScan.icons(of: pids, before: edge)
        }
    }

    /// The line on the left of which the icons are, once they have stopped moving.
    private static func edge(of bar: MenuBar) async -> CGFloat? {
        var last: CGFloat?
        for _ in 0 ..< 40 {
            if Task.isCancelled { return nil }
            let edge = bar.edge
            if edge != nil, edge == last { return edge }
            last = edge
            try? await Task.sleep(for: .milliseconds(50))
        }
        return last
    }

    private static func source(_ item: MenuBarScan.Item, of app: NSRunningApplication) -> Source? {
        if let system = SystemIcon(owner: app.bundleIdentifier, identifier: item.identifier, label: item.label) { return .system(system) }
        guard let path = app.bundleURL?.path, case .app(let main) = IconTarget(owner: path) else { return nil }
        return .app(main)
    }

    private static func target(_ source: Source?) -> IconTarget {
        switch source {
        case .system(let icon): icon.target
        case .app(let path): .app(path)
        case nil: .menu
        }
    }

    private static func name(_ item: MenuBarScan.Item, of app: NSRunningApplication, multiple: Bool) -> String {
        let owner = app.localizedName ?? app.bundleIdentifier ?? "?"
        if SystemIcon(owner: app.bundleIdentifier, identifier: item.identifier, label: item.label) != nil { return item.label ?? owner }
        // An app with several icons needs their own names to tell them apart.
        return multiple ? [owner, item.label].compactMap { $0 }.joined(separator: " · ") : owner
    }

    /// Opens the permission in System Settings and waits until it is given.
    func ask(thenShow: Bool = true) {
        guard !AXIsProcessTrusted() else { return refresh() }
        close()
        waiting?.cancel()
        // macOS may suppress a repeated prompt. On retry, take the user to
        // Accessibility without resetting the permission of another build.
        if !requestedAccess {
            requestedAccess = true
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        } else {
            let modern = "com.apple.settings.PrivacySecurity.extension"
            let legacy = "com.apple.preference.security"
            for page in [modern, legacy] {
                if let url = URL(string: "x-apple.systempreferences:\(page)?Privacy_Accessibility"),
                   NSWorkspace.shared.open(url) { break }
            }
        }
        waiting = Task {
            for _ in 0 ..< 300 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                if AXIsProcessTrusted() {
                    refresh()
                    if thenShow { show() }
                    return
                }
            }
        }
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

    /// Opens the app of an icon, or its page in System Settings. The menu bar stays as it is.
    func open(_ icon: Icon) {
        showing?.cancel()
        revealed = false
        guard icon.target != .music else { return showMusic() }
        close()
        switch icon.target {
        case .settings(let page):
            if let url = URL(string: "x-apple.systempreferences:\(page)") { NSWorkspace.shared.open(url) }
        case .app(let path) where icon.element == nil:
            AppCatalog.open(path)
        case .app(let path) where !onlyIcons.contains(path):
            showing = Task {
                if await Self.launch(path, owner: icon.pid) || Task.isCancelled { return }
                onlyIcons.insert(path)
                await openMenu(icon)
            }
        case .search:
            if let element = icon.element { Task.detached { MenuBarScan.press(element) } }
        case .app, .menu, .music:
            showing = Task { await openMenu(icon) }
        }
    }

    /// Asks an app to come forward, the way a click in the Dock does. False when it has nothing to show except its icon.
    private static func launch(_ path: String, owner: pid_t) async -> Bool {
        guard let app = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init()) else { return false }
        for _ in 0 ..< 15 {
            if app.activationPolicy == .regular || MenuBarScan.hasWindow(app.processIdentifier) || MenuBarScan.hasWindow(owner) { return true }
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { return true }
        }
        return false
    }

    /// Opens the icon's own menu. The menu appears next to the icon, so the icons come back until it closes.
    private func openMenu(_ icon: Icon) async {
        guard let element = icon.element else { return }
        let hidden = MenuBarScan.position(of: element)
        let moves = bar?.hides == true && !revealed
        revealed = true
        if moves { await Self.settle(element, from: hidden) }
        guard !Task.isCancelled else { return }
        let before = MenuBarScan.windows(of: icon.pid)
        // The call can last as long as the menu is open.
        Task.detached { MenuBarScan.press(element) }
        var opened = false, quiet = 0
        // Some icons only listen to a real click. They stay for eight seconds, so that the user can do it.
        while !Task.isCancelled, quiet < (opened ? 4 : 80) {
            try? await Task.sleep(for: .milliseconds(100))
            let isOpen = !MenuBarScan.windows(of: icon.pid).subtracting(before).isEmpty
            opened = opened || isOpen
            quiet = isOpen ? 0 : quiet + 1
        }
        if !Task.isCancelled { revealed = false }
    }

    /// Waits until the icon has left its hidden place and stands still.
    private static func settle(_ element: AXUIElement, from hidden: CGPoint?) async {
        var last = hidden
        for _ in 0 ..< 25 {
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            let now = MenuBarScan.position(of: element)
            if now != hidden, now == last { return }
            last = now
        }
    }

    /// Shows made-up icons in pictures.
    func preview(_ icons: [(name: String, image: NSImage)], allowed: Bool) {
        self.allowed = allowed
        self.icons = icons.map { Icon(id: $0.name, key: $0.name, name: $0.name, image: $0.image, target: .menu, pid: 0, element: nil) }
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

    /// Whether an app shows a normal window, not just a menu or something invisible.
    static func hasWindow(_ pid: pid_t) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { window in
            guard window[kCGWindowOwnerPID as String] as? pid_t == pid, window[kCGWindowLayer as String] as? Int == 0,
                  window[kCGWindowAlpha as String] as? Double ?? 1 > 0.1, let bounds = window[kCGWindowBounds as String] as? [String: CGFloat] else { return false }
            return (bounds["Width"] ?? 0) > 60 && (bounds["Height"] ?? 0) > 40
        }
    }

    /// Open menus and popovers of an app. Its normal windows stay out, because they don't close with a click elsewhere.
    static func windows(of pid: pid_t) -> Set<Int> {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(list.filter { $0[kCGWindowOwnerPID as String] as? pid_t == pid && ($0[kCGWindowLayer as String] as? Int ?? 0) > 0 }
            .compactMap { $0[kCGWindowNumber as String] as? Int })
    }
}
