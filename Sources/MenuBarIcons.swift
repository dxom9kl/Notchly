import AppKit
import ApplicationServices
import Combine
import UniformTypeIdentifiers

/// Real menu extras, their running helpers and saved choices. Older macOS
/// versions use a movable divider instead of per-app visibility.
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
    @Published private(set) var inventory: [Icon] = []
    @Published private(set) var visibility = MenuVisibility.State.idle
    @Published private var selection: MenuVisibilitySelection
    @Published private var exceptions = Set<String>()
    private var frontChange: AnyCancellable?
    private var conditions = (battery:false, display:false, call:false)
    var onRuleDemand: ((Set<AwakeReason>) -> Void)?
    let modern = MenuVisibilityAPI.modern
    private let filter = MenuVisibility()
    private var deviceCheck: Task<Void, Never>?
    private var deviceActivity: MenuDevices.Activity?
    private var confirmedIndicator: MenuMicrophone.Position?
    private var microphoneNotice: MenuMicrophone.Notice?
    private var indicatorExpiry: Task<Void, Never>?
    @Published private(set) var showingMicrophone = false
    private var temporarilyVisible: String?
    private var index = MenuStatusOwners.Index()
    private var registry: MenuStatusOwners.Registry
    private var sweep: MenuStatusOwners.Sweep?
    private var rescan: Task<Void, Never>?
    private var activation: AnyCancellable?
    private var session: AnyCancellable?
    private var suspended = false
    private var host: pid_t?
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
    let accessApp: AccessibilityApp
    private let accessGuide = AccessibilityGuide()
    private var showing: Task<Void, Never>?
    private var looking: Task<Void, Never>?
    private var changes: AnyCancellable?
    private let scanner = Scanner()
    private var pictures: [Source: NSImage] = [:]
    /// Apps that turned out to have no window of their own.
    private var onlyIcons: Set<String> = []

    init(defaults: UserDefaults = .standard) {
        accessApp = AccessibilityApp(url: Bundle.main.bundleURL, defaults: defaults, replacing: OtherCopies.previousName)
        pins = MenuBarPins(defaults)
        selection = MenuVisibilitySelection(defaults)
        registry = MenuStatusOwners.Registry(defaults)
        accessApp.rememberIfAllowed(allowed)
        filter.onChange = { [weak self] state in
            self?.visibility = state
            if state != .applying { self?.bar?.checkItem() }
        }
    }

    func attach() {
        let center = NotificationCenter.default
        activation = center.publisher(for: NSApplication.didBecomeActiveNotification)
            .merge(with: center.publisher(for: NSWindow.didBecomeKeyNotification))
            .debounce(for: .milliseconds(160), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.checkAccess() }
        let workspace = NSWorkspace.shared.notificationCenter
        session = workspace.publisher(for: NSWorkspace.willSleepNotification)
            .merge(with: workspace.publisher(for: NSWorkspace.sessionDidResignActiveNotification))
            .map { _ in true }
            .merge(with: workspace.publisher(for: NSWorkspace.didWakeNotification)
                .merge(with: workspace.publisher(for: NSWorkspace.sessionDidBecomeActiveNotification))
                .map { _ in false })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] inactive in
                guard let self, modern else { return }
                suspended = inactive
                if inactive { stop() }
                else { refresh() }
            }
    }

    func checkAccess() {
        bar?.checkItem()
        if AXIsProcessTrusted() != allowed { refresh() }
    }

    func restoreButton() {
        resetDeviceCheck()
        bar?.restoreButton()
        refresh()
    }

    var visibleIcons: [Icon] { inventory.filter { !isHidden($0) || exceptions.contains($0.key) } }
    /// A shortcut that found no room in the bar stays here.
    var hiddenIcons: [Icon] { (icons ?? []).filter { icon in modern || !isPinned(icon) || bar.map { !$0.draws(icon) } ?? false } }
    var hasSelection: Bool { !selection.hidden.isEmpty }
    var canUndo: Bool { selection.previous != nil && selection.previous != selection.hidden }
    var inactiveCount: Int { selection.hidden.subtracting(inventory.map(\.key)).count }

    func isHidden(_ item: Icon) -> Bool { selection.hidden.contains(item.key) }

    func rule(_ icon:Icon) -> MenuVisibilitySelection.ShowWhen { selection.rules[icon.key] ?? .never }
    func setRule(_ rule:MenuVisibilitySelection.ShowWhen, for icon:Icon) {
        guard modern, inventory.contains(where:{ $0.key == icon.key }) else { return }
        selection.setRule(rule,for:icon.key)
        syncVisibility()
    }

    func updateRules(onBattery:Bool, external:Bool, call:Bool) {
        conditions = (onBattery,external,call)
        guard modern, allowed, !suspended, bar?.hides == true,
              !selection.rules.isEmpty, currentExceptions() != exceptions else { return }
        syncVisibility()
    }

    private func currentExceptions() -> Set<String> {
        selection.exceptions(active:frontChange == nil ? nil:NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                             onBattery:conditions.battery,external:conditions.display,call:conditions.call)
    }

    private func observeRules() {
        // Keep rules for the next launch, but only monitor live owners.
        // The inventory includes menu-only helpers such as Little Snitch.
        let active = Set(inventory.compactMap { isHidden($0) ? selection.rules[$0.key] : nil })
        var demand = Set<AwakeReason>()
        if active.contains(.display) { demand.insert(.externalDisplay) }
        if active.contains(.call) { demand.insert(.meeting) }
        onRuleDemand?(demand)
        if active.contains(.foreground) {
            if frontChange == nil {
                frontChange = NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didActivateApplicationNotification)
                    .debounce(for:.milliseconds(200),scheduler:DispatchQueue.main)
                    .sink { [weak self] _ in
                        guard let self, currentExceptions() != exceptions else { return }
                        syncVisibility()
                    }
            }
        } else { frontChange = nil }
        let next = currentExceptions()
        if exceptions != next { exceptions = next }
    }

    func setHidden(_ item: Icon, _ value: Bool) {
        guard modern, inventory.contains(where: { $0.key == item.key }) else { return }
        if !value { sweep?.keep.insert(item.key) }
        selection.mark([item.key], hidden: value)
        syncVisibility()
    }

    func setAllHidden(_ value: Bool) {
        guard modern else { return }
        rescan?.cancel()
        sweep = nil
        if value, bar?.hides == true, allowed {
            let apps = Self.runningOwners()
            sweep = .init(running: apps.compactMapValues(\.bundleIdentifier))
        }
        if value {
            selection.checkpoint()
            selection.mark(Set(inventory.map(\.key)), hidden: true)
        }
        else { selection.reset() }
        syncVisibility()
        if bar?.hides == true, allowed { checkLayout(after: value ? [430, 670, 1100] : [450]) }
    }

    func undoBulkEdit() {
        guard modern, canUndo else { return }
        rescan?.cancel()
        sweep = nil
        selection.undo()
        syncVisibility()
        if bar?.hides == true, allowed { checkLayout(after: [300, 700]) }
    }

    /// Wait for MenuBarAgent's layout transitions, without polling continuously.
    private func checkLayout(after delays: [Int]) {
        rescan?.cancel()
        rescan = Task { [weak self] in
            for delay in delays {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard let self, !Task.isCancelled, allowed, bar?.hides == true else { return }
                refresh()
                await looking?.value
            }
            if !Task.isCancelled {
                self?.sweep = nil
                self?.rescan = nil
            }
        }
    }

    func stop() {
        frontChange = nil
        onRuleDemand?([])
        showing?.cancel()
        looking?.cancel()
        rescan?.cancel()
        rescan = nil
        sweep = nil
        index = .init()
        temporarilyVisible = nil
        filter.restore()
        stopDeviceCheck()
    }

    private func stopDeviceCheck() {
        deviceCheck?.cancel()
        deviceCheck = nil
        deviceActivity = nil
        clearIndicator()
    }

    private func clearIndicator() {
        indicatorExpiry?.cancel()
        indicatorExpiry = nil
        confirmedIndicator = nil
        microphoneNotice?.close()
        microphoneNotice = nil
        if showingMicrophone { showingMicrophone = false }
        bar?.showMicrophone(false)
    }

    func resetDeviceCheck() {
        guard modern else { return }
        filter.restore()
        stopDeviceCheck()
    }

    private func syncVisibility() {
        guard modern, allowed else { return }
        guard !suspended, bar?.hides == true else {
            icons = inventory.filter(isHidden)
            return
        }
        observeRules()
        icons = inventory.filter { isHidden($0) && !exceptions.contains($0.key) }
        registry.remember(index.aliases, hidden: selection.hidden.union(selection.previous ?? []))
        guard icons?.isEmpty == false else {
            filter.restore()
            stopDeviceCheck()
            return
        }
        // Outside /Applications, the operating system can hide Notchly itself
        // even though it is explicitly in the list of allowed apps.
        guard Bundle.main.bundleURL.path.hasPrefix("/Applications/") else {
            filter.restore(.needsInstall)
            stopDeviceCheck()
            return
        }
        if deviceCheck == nil {
            // Only run the safety check while the user has actually hidden an app.
            deviceCheck = Task(priority: .utility) { [weak self] in
                let monitor = MenuDevices.Monitor()
                while !Task.isCancelled {
                    let activity = await monitor.activity()
                    guard !Task.isCancelled, let self else { return }
                    guard AXIsProcessTrusted() else { self.refresh(); return }
                    self.bar?.checkItem()
                    if self.deviceActivity != activity {
                        self.deviceActivity = activity
                        self.applyVisibility()
                    }
                    if self.showingMicrophone { await self.verifyIndicator() }
                    do {
                        if self.microphoneNotice != nil { try await Task.sleep(for: .milliseconds(120)) }
                        else { try await Task.sleep(for: .seconds(1), tolerance: .milliseconds(120)) }
                    } catch { return }
                }
            }
        } else {
            applyVisibility()
        }
    }

    /// The host may need a layout pass to take the drawer out of overflow.
    /// Until the actual button is verified, the temporary indicator must stay visible.
    private func verifyIndicator() async {
        if let microphoneNotice {
            guard microphoneNotice.visible else {
                if visibility == .active || visibility == .applying { loseIndicator() }
                return
            }
            if visibility == .missingIndicator { applyVisibility() }
            guard visibility == .active else { return }
        }
        guard let position = bar?.microphonePosition else {
            if microphoneNotice == nil { loseIndicator() }
            return
        }
        let notice = microphoneNotice
        let started = ContinuousClock.now
        let visible = await Task.detached(priority: .utility) {
            MenuMicrophone.isVisible(position, remoteFrames: MenuBarScan.ownFrames)
        }.value
        guard !Task.isCancelled, showingMicrophone, notice === microphoneNotice else { return }
        guard visible, started.duration(to: .now) < .seconds(1), position == bar?.microphonePosition else {
            if notice == nil {
                // A width change can move the dot while the AX request is in flight.
                if let confirmedIndicator, confirmedIndicator != bar?.microphonePosition { applyVisibility() }
                else { loseIndicator() }
            }
            return
        }
        microphoneNotice?.close()
        microphoneNotice = nil
        expireIndicator()
        if confirmedIndicator != position {
            confirmedIndicator = position
            applyVisibility()
        }
    }

    /// Bound both the initial layout transition and the lifetime of every AX result.
    private func expireIndicator() {
        indicatorExpiry?.cancel()
        indicatorExpiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            self?.loseIndicator()
        }
    }

    private func loseIndicator() {
        guard showingMicrophone else { return }
        indicatorExpiry?.cancel()
        indicatorExpiry = nil
        confirmedIndicator = nil
        if visibility != .refused && visibility != .unavailable && visibility != .missingIndicator {
            filter.restore(.missingIndicator)
        }
        microphoneNotice?.close()
        microphoneNotice = nil
    }

    private func applyVisibility() {
        guard let deviceActivity, allowed, let bar, bar.hides else { return }
        if deviceActivity == .microphone && bar.hideDuringMicrophone {
            if !showingMicrophone || (confirmedIndicator != nil && confirmedIndicator != bar.microphonePosition) {
                confirmedIndicator = nil
                showingMicrophone = true
                bar.showMicrophone(true)
                microphoneNotice = MenuMicrophone.Notice()
                expireIndicator()
            }
            let verified = confirmedIndicator != nil && confirmedIndicator == bar.microphonePosition
            guard verified || microphoneNotice?.visible == true else {
                self.confirmedIndicator = nil
                filter.restore(.missingIndicator)
                return
            }
        } else {
            switch deviceActivity {
            case .camera: filter.restore(.camera)
            case .microphone: filter.restore(.microphone)
            case .unknown: filter.restore(.paused)
            case .idle: break
            }
            clearIndicator()
            guard deviceActivity == .idle else { return }
        }
        // Some menu-only clients run without the enclosing app (Little Snitch).
        // Include both identities when allowing an owner back into the bar.
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
            .union(index.groups.keys)
        let policy = selection.policy(running: running, inventory: Set(inventory.map(\.key)),
                                      aliases: index.aliases, revealing: temporarilyVisible, exceptions: exceptions)
        filter.apply(policy)
    }

    var pinnedIcons: [Icon] {
        modern ? [] : pins.selected(from: icons ?? [], key: \.key)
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
        rescan?.cancel()
        rescan = nil
        sweep = nil
        selection.reset()
        syncVisibility()
        updatePins()
    }

    private func updatePins() {
        let chosen = revealed ? [] : pinnedIcons
        bar?.setPins(left: chosen.filter { place($0) == .left }, right: chosen.filter { place($0) == .right }) {
            [weak self] icon in self?.open(icon)
        }
        // Keep status owners in sync without polling every running application. Before macOS 27 only the shortcuts
        // need that, because the page and the popup look for themselves when they open.
        guard bar?.hides == true, allowed, modern || !pins.keys.isEmpty else { changes = nil; return }
        guard changes == nil else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        // Apps without a Dock icon start and quit without a notification, and most menu bar apps are like that.
        let apps = NSWorkspace.shared.publisher(for: \.runningApplications)
            .map { Set($0.filter { $0.activationPolicy != .prohibited }.compactMap(\.bundleIdentifier)) }
            .removeDuplicates().dropFirst().map { _ in }
        changes = workspace.publisher(for: NSWorkspace.didWakeNotification)
            .merge(with: workspace.publisher(for: NSWorkspace.sessionDidBecomeActiveNotification),
                   NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification))
            .map { _ in }.merge(with: apps)
            .debounce(for: .milliseconds(550), scheduler: DispatchQueue.main)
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
        if allowed != trusted {
            allowed = trusted
            accessApp.rememberIfAllowed(trusted)
        }
        looking?.cancel()
        if missingDivider { missingDivider = false }
        if modern {
            guard !suspended else { return }
            bar?.checkItem()
            updatePins()
            guard trusted, bar?.hides == true else {
                stop()
                if !inventory.isEmpty { inventory = [] }
                if icons != nil { icons = nil }
                return
            }
            // A relaunched MenuBarAgent no longer owns the old assertion.
            // Keep the user's inventory and issue the same choices again.
            let nextHost = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first?.processIdentifier
            let replacement = host != nil && nextHost != host
            if replacement { resetDeviceCheck() }
            host = nextHost
            let initial = replacement || icons == nil || index.groups.isEmpty
            loadStatusOwners()
            if initial && sweep == nil && rescan == nil { checkLayout(after: [650, 1300]) }
            return
        }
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

    private static func runningOwners() -> [pid_t: NSRunningApplication] {
        let candidates = NSWorkspace.shared.runningApplications.filter { app in
            guard let id = app.bundleIdentifier, MenuVisibilitySelection.isUserApp(id),
                  app.bundleURL?.pathExtension.lowercased() == "app" else { return false }
            return !app.isTerminated && app.processIdentifier != getpid()
        }
        return Dictionary(candidates.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Keep one row per enclosing application. A nested status helper can
    /// have its own identifier and still share the containing app's icon.
    private func loadStatusOwners() {
        looking = Task {
            let running = Self.runningOwners()
            let found = await scanner.owners(Array(running.keys))
            guard !Task.isCancelled else { return }
            let reported = Set(found.map(\.pid))
            let live = running.compactMap { pid, app -> MenuStatusOwners.Client? in
                guard !app.isTerminated, let id = app.bundleIdentifier, let path = app.bundleURL?.path else { return nil }
                return .resolve(pid: pid, identifier: id, path: path)
            }
            let clients = live.filter { reported.contains($0.pid) }
                + registry.recover(live: live, reported: reported, hidden: selection.hidden)
            // An overflow or an incomplete AX snapshot must not evict a known
            // button while its verified process is still running.
            index.update(clients, running: running.compactMapValues(\.bundleIdentifier),
                         hidden: selection.hidden, keepVisible: true)
            if clients.contains(where: { $0.owner != $0.identifier && selection.hidden.contains($0.identifier) }) {
                selection.groupHelpers(index.aliases)
            }
            if let sweep {
                let more = sweep.additions(in: index).subtracting(selection.hidden)
                if !more.isEmpty { selection.mark(more, hidden: true) }
            }
            let next = index.groups.compactMap { key, members -> Icon? in
                let publisher = members.first { reported.contains($0.pid) } ?? members.first
                guard let pid = publisher?.pid, let app = running[pid], let path = app.bundleURL?.path,
                      case .app(let main) = IconTarget(owner: path) else { return nil }
                let cached = inventory.first { $0.key == key && $0.target == .app(main) }
                let element = found.first { $0.pid == pid }?.element ?? (cached?.pid == pid ? cached?.element : nil)
                let picture = cached?.image ?? (path == main ? app.icon : NSWorkspace.shared.icon(forFile: main))
                    ?? NSWorkspace.shared.icon(for: .application)
                return Icon(id: key, key: key, name: cached?.name ?? AppCatalog.name(main), image: picture,
                            target: .app(main), pid: pid, element: element)
            }
            inventory = next.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            syncVisibility()
        }
    }

    /// A second refresh cannot fan out more AX calls while the first is still running.
    private actor Scanner {
        func owners(_ pids: [pid_t]) -> [MenuBarScan.Item] {
            Task.isCancelled ? [] : MenuBarScan.statusOwners(pids)
        }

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
        guard !AXIsProcessTrusted() else {
            accessGuide.dismiss()
            return refresh()
        }
        close()
        accessGuide.show(accessApp) { [weak self] in
            self?.refresh()
            if thenShow { self?.show() }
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
        if modern {
            guard allowed, isHidden(icon), bar?.hides == true else { return }
            showing?.cancel()
            close()
            // Expose just this one owner while opening the original. Expanding the whole
            // menu bar here would bring back the system overflow chevrons.
            temporarilyVisible = icon.key
            applyVisibility()
            showing = Task { [weak self] in
                guard let self else { return }
                defer {
                    if !Task.isCancelled {
                        temporarilyVisible = nil
                        applyVisibility()
                    }
                }
                for _ in 0..<100 where visibility == .applying {
                    do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
                }
                // MenuBarAgent can replace the original AX button after a
                // reveal. Resolve a fresh button, including on a slow display.
                for delay in [160, 180, 320] {
                    do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                    guard !Task.isCancelled, isHidden(icon), AXIsProcessTrusted(), let members = index.groups[icon.key] else { return }
                    let pids = members.filter { NSRunningApplication(processIdentifier: $0.pid)?.bundleIdentifier == $0.identifier }.map(\.pid)
                    guard !pids.isEmpty else { return }
                    let buttons = await scanner.owners(pids)
                    if let target = buttons.first(where: { $0.pid == icon.pid }) ?? buttons.first, !Task.isCancelled {
                        await pressAndWait(target.element, pid: target.pid)
                        return
                    }
                }
                if let original = icon.element, !Task.isCancelled {
                    await pressAndWait(original, pid: icon.pid)
                } else if !Task.isCancelled {
                    // A custom view may implement only mouseDown. Leave its
                    // original visible long enough to interact with it.
                    try? await Task.sleep(for: .seconds(8))
                }
            }
            return
        }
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
        let pid = app.processIdentifier
        for _ in 0 ..< 15 {
            if Task.isCancelled || app.activationPolicy == .regular { return true }
            if await Task.detached(priority: .userInitiated, operation: {
                MenuBarScan.hasWindow(pid, owner: owner)
            }).value { return true }
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { return true }
        }
        return false
    }

    /// Opens the icon's own menu. The menu appears next to the icon, so the icons come back until it closes.
    private func openMenu(_ icon: Icon) async {
        guard let element = icon.element else { return }
        let hidden = await Task.detached(priority: .userInitiated) { MenuBarScan.position(of: element) }.value
        guard !Task.isCancelled else { return }
        let moves = bar?.hides == true && !revealed
        revealed = true
        if moves { await Self.settle(element, from: hidden) }
        guard !Task.isCancelled else { return }
        await pressAndWait(element, pid: icon.pid)
        if !Task.isCancelled { revealed = false }
    }

    private func pressAndWait(_ element: AXUIElement, pid: pid_t) async {
        let before = await Task.detached(priority: .userInitiated) { MenuBarScan.windows(of: pid) }.value
        guard !Task.isCancelled else { return }
        // The call can last as long as the menu is open.
        Task.detached { MenuBarScan.press(element) }
        var opened = false, quiet = 0
        // Some icons only listen to a real click. They stay for eight seconds, so that the user can do it.
        // Only one outstanding WindowServer request. Once a menu is visible
        // poll less often, then use a short debounce for submenu transitions.
        while !Task.isCancelled, quiet < (opened ? 3 : 80) {
            do { try await Task.sleep(for: .milliseconds(opened && quiet == 0 ? 200 : 100)) }
            catch { return }
            let isOpen = await Task.detached(priority: .utility) {
                !MenuBarScan.windows(of: pid).isSubset(of: before)
            }.value
            opened = opened || isOpen
            quiet = isOpen ? 0 : quiet + 1
        }
    }

    /// Waits until the icon has left its hidden place and stands still.
    private static func settle(_ element: AXUIElement, from hidden: CGPoint?) async {
        var last = hidden
        for _ in 0 ..< 25 {
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            let now = await Task.detached(priority: .userInitiated) { MenuBarScan.position(of: element) }.value
            if now != hidden, now == last { return }
            last = now
        }
    }

    /// Shows made-up icons in pictures.
    func preview(_ icons: [(name: String, image: NSImage)], allowed: Bool, hiddenCount: Int? = nil) {
        guard bar == nil else { return }
        self.allowed = allowed
        self.icons = icons.map { Icon(id: $0.name, key: $0.name, name: $0.name, image: $0.image, target: .menu, pid: 0, element: nil) }
        if modern {
            inventory = self.icons ?? []
            selection = MenuVisibilitySelection(nil)
            selection.mark(Set(inventory.prefix(hiddenCount ?? icons.count).map(\.key)), hidden: true)
            syncVisibility()
        }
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

    /// On macOS 27 a real menu extra can have no position, especially in overflow.
    static func statusOwners(_ pids: [pid_t]) -> [Item] {
        guard !pids.isEmpty else { return [] }
        let candidates = Set(pids)
        for agent in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent") {
            let host = agent.processIdentifier
            let app = AXUIElementCreateApplication(host)
            AXUIElementSetMessagingTimeout(app, 0.25)
            guard let windows: [AXUIElement] = value(kAXWindowsAttribute, of: app), !windows.isEmpty else { continue }
            let buttons = MenuStatusOwners.find(in: windows, host: host, candidates: candidates, pid: { element in
                var owner: pid_t = 0
                guard AXUIElementGetPid(element, &owner) == .success else { return nil }
                return owner
            }, role: { element in
                value(kAXRoleAttribute, of: element)
            }, children: { element in
                value(kAXChildrenAttribute, of: element) ?? []
            })
            if !buttons.isEmpty {
                return buttons.map { Item(pid: $0.pid, index: 0, x: 0, label: nil, identifier: nil, element: $0.button) }
            }
        }
        // Only early versions expose extras per client. Don't query every
        // application if all its items are hidden on a recent macOS.
        guard !ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 27, minorVersion: 2, patchVersion: 0)) else { return [] }
        let lock = NSLock()
        var found: [Item] = []
        DispatchQueue.concurrentPerform(iterations: pids.count) { index in
            let pid = pids[index]
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.25)
            guard let bar: AXUIElement = value("AXExtrasMenuBar", of: app),
                  let children: [AXUIElement] = value(kAXChildrenAttribute, of: bar),
                  let element = children.first else { return }
            let item = Item(pid: pid, index: 0, x: 0, label: nil, identifier: nil, element: element)
            lock.withLock { found.append(item) }
        }
        return found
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

    /// On recent systems the local button can have no window. Ask the host for
    /// our own button on each display, without reading other apps' menu titles.
    static func ownFrames() -> [CGRect] {
        var frames = [CGRect]()
        for agent in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent") {
            let host = agent.processIdentifier
            let app = AXUIElementCreateApplication(host)
            AXUIElementSetMessagingTimeout(app, 0.2)
            guard let windows: [AXUIElement] = value(kAXWindowsAttribute, of: app) else { continue }
            for window in windows {
                let item = MenuStatusOwners.find(in: [window], host: host, candidates: [getpid()], pid: { element in
                    var pid: pid_t = 0
                    return AXUIElementGetPid(element, &pid) == .success ? pid : nil
                }, role: { value(kAXRoleAttribute, of: $0) },
                   children: { value(kAXChildrenAttribute, of: $0) ?? [] }).first
                guard let button = item?.button, let origin = position(of: button),
                      let raw: AXValue = value(kAXSizeAttribute, of: button) else { continue }
                var size = CGSize.zero
                if AXValueGetValue(raw, .cgSize, &size) { frames.append(CGRect(origin: origin, size: size)) }
            }
        }
        return frames
    }

    static func press(_ element: AXUIElement) {
        let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
        if result == .actionUnsupported { AXUIElementPerformAction(element, kAXShowMenuAction as CFString) }
    }

    /// Whether an app shows a normal window, not just a menu or something invisible.
    static func hasWindow(_ pid: pid_t, owner: pid_t) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { window in
            guard let found = window[kCGWindowOwnerPID as String] as? pid_t, found == pid || found == owner,
                  window[kCGWindowLayer as String] as? Int == 0,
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
