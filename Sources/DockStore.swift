import AppKit
import Combine
import UniformTypeIdentifiers

extension NSScreen {
    var dockDisplayID: CGDirectDisplayID { (deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0 }
    var dockKey: String {
        if let uuid = CGDisplayCreateUUIDFromDisplayID(dockDisplayID)?.takeRetainedValue() {
            return CFUUIDCreateString(nil, uuid) as String
        }
        return "screen-\(dockDisplayID)"
    }
    var internalPanel: Bool { CGDisplayIsBuiltin(dockDisplayID) != 0 }
}

extension DockEntry {
    static func pickedURL(_ url: URL) -> Self? {
        let isFolder = url.isFileURL && (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        return .from(url, folder: isFolder)
    }

    var url: URL? {
        switch kind {
        case .application,.folder,.file: URL(fileURLWithPath:value)
        case .link: URL(string:value)
        default: nil
        }
    }
    var glyph: String {
        switch kind {
        case .application: "app.fill"
        case .file: "doc.fill"
        case .folder: "folder.fill"
        case .link: "globe"
        case .widget: widget?.symbol ?? options["localIcon"] ?? "square.dashed"
        case .group: "square.grid.2x2.fill"
        case .divider: "rectangle.split.2x1"
        }
    }

    static func systemPins(_ domain: [String:Any]) -> [DockEntry] {
        var seen = Set<String>()
        return ["persistent-apps","persistent-others"].flatMap { domain[$0] as? [[String:Any]] ?? [] }.compactMap { item in
            guard let tile = item["tile-data"] as? [String:Any] else { return nil }
            let file = (tile["file-data"] ?? tile["url"]) as? [String:Any]
            guard let text = file?["_CFURLString"] as? String, let url = URL(string:text),
                  let entry = pickedURL(url), let key = entry.pinKey, seen.insert(key).inserted else { return nil }
            return entry
        }
    }
}

extension NSRunningApplication {
    var dockRunningKey: String {
        DockOptions.runningKey(identifier:bundleIdentifier,path:bundleURL?.path ?? "")
    }
    var dockCanQuit: Bool {
        self != NSRunningApplication.current && !isTerminated && bundleIdentifier != "com.apple.finder" &&
            (activationPolicy == .regular || activationPolicy == .accessory)
    }
}

struct DockSlot: Identifiable {
    enum Role { case item, workspace, add, trash, finder, running, separator, more }
    let id: String
    let role: Role
    let name: String
    let glyph: String
    var entry: DockEntry?
    var app: NSRunningApplication?
    var image: NSImage?
    var stamp: IconStamp?
    var width: CGFloat { role == .separator ? 0.24 : entry?.units ?? 1 }
    var divider: Bool { role == .separator || entry?.kind == .divider }
    var appPath: String? { entry?.kind == .application ? entry?.value : app?.bundleURL?.path }
    var pinned: Bool { role == .item }
    static var overflow: Self { .init(id:"more", role:.more, name:tr("Ще", "More"), glyph:"ellipsis") }
}

@MainActor
final class DockStore: ObservableObject {
    @Published var options: DockOptions {
        didSet {
            guard options != oldValue else { return }
            write?.cancel()
            let job = DispatchWorkItem { [weak self] in self?.flush() }
            write = job
            DispatchQueue.main.asyncAfter(deadline:.now()+0.15, execute:job)
        }
    }
    @Published private(set) var running: [NSRunningApplication] = []
    @Published private(set) var activePID: pid_t = 0
    @Published private(set) var revision = 0
    @Published var message: String?
    @Published var nativeStatus = NativeDockLayout.Status.off
    @Published var shortcutsFailed = Set<String>()
    @Published var utilityConflicts = Set<String>()
    @Published var spaceConflicts = Set<UUID>()
    @Published var viewLocalWidgets = false
    @Published var editing: UUID?
    /// What a click in the gallery took away. Another click brings it back with its note, city and size.
    var taken = [String:DockEntry]()
    @Published var previewing: DockTheme?
    @Published private(set) var batterySaver = false
    @Published private(set) var trashFull = false
    @Published private(set) var trashUnavailable = false
    lazy var trash = TrashWatch { [weak self] status in
        guard let self else { return }
        if trashUnavailable != (status == .unavailable) { trashUnavailable = status == .unavailable }
        if status != .unavailable,trashFull != (status == .full) { trashFull = status == .full }
    }
    @Published var windowCounts = [pid_t:Int]()
    @Published var appBadges = [pid_t:String]()
    private var write: DispatchWorkItem?
    private var updates = Set<AnyCancellable>()
    private var images = [String:NSImage]()
    /// Icons that apps draw themselves, like the one that people choose in ChatGPT.
    let tiles = DockTiles()
    private var versions = [String:Date]()
    private var identifiers = [String:String]()
    private var pending = Set<String>()
    private var fineness = 0
    /// How fine every picture is. The old ones stay until the new ones are there, otherwise icons would blink while people change their size.
    private var sides:[String:Int] = [:]
    private var stack: [pid_t] = []
    private var accessoryWindows = Set<pid_t>()
    // Menu bar apps can keep running after the last window closes. Only explicit
    // pins use this lookup. They never add a helper to the switcher or running row.
    private var accessoryByPath: [String:NSRunningApplication] = [:]
    /// An explicitly hidden menu bar app is still manageable after its last window closes.
    var hiddenAccessories: [NSRunningApplication] {
        guard !options.hiddenRunningApps.isEmpty else { return [] }
        return accessoryByPath.values.filter { options.hiddenRunningApps[$0.dockRunningKey] != nil }
    }
    private let defaults: UserDefaults
    private var dismissed: Task<Void,Never>?
    var settings: () -> Void = {}
    var displaySettings: (SettingsPage) -> Void = { _ in }
    var openPage: (SectionID) -> Void = { _ in }
    var reservedFrames: [String:CGRect] = [:]
    var reservedThemes: [String:DockTheme] = [:]

    /// A hidden or side-mounted Dock has no reserved bottom frame.
    func popupTheme(on screen:String) -> DockTheme {
        let profile = options.profile(on:screen)
        if profile.id == options.selected,let previewing { return previewing }
        return profile.theme
    }
    var toggleWindows: () -> Void = {}
    var showStudio: () -> Void = {}
    var refreshWindows: () -> Void = {}
    var restoreSystem: () -> Void = {}
    let local:LocalWidgets
    let care:DockCare
    let icons:IconDesk

    static let finderPath = "/System/Library/CoreServices/Finder.app"
    static let apps = ["/Applications/Safari.app", "/System/Applications/Messages.app", "/System/Applications/Calendar.app",
                       "/System/Applications/Music.app", "/System/Applications/System Settings.app"]
    static let preview = Bundle.main.object(forInfoDictionaryKey:"NotchlyPreview") as? Bool == true

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.local = LocalWidgets(defaults)
        self.care = DockCare(defaults)
        self.icons = IconDesk(disk:defaults === UserDefaults.standard ? IconDesk.support:nil)
        var initial = DockOptions(applications: Self.apps.filter { FileManager.default.fileExists(atPath:$0) })
        initial.enabled = Self.preview
        if Self.preview {
            initial.setFlag("windows.switcher",true)
            initial.preferences["windows.style"] = WindowPresentation.dock.rawValue
            initial.showAdd = false
            initial.active.theme = .spectrum
            initial.pet = .hamster
            initial.setFlag("workspaceButton",false)
            initial.setFlag("groupRunning",true)
        }
        if let data = defaults.data(forKey:DockOptions.key) {
            if let saved = DockOptions.decode(data,defaults:initial) { initial = saved }
            else {
                if defaults.data(forKey:DockOptions.key+".recovery") == nil { defaults.set(data,forKey:DockOptions.key+".recovery") }
                initial.enabled = false
            }
        }
        let noted = initial.flag("dock.system.resume")
        initial.beginSession()
        options = initial
        // After a crash there must be no note any more.
        if noted { flush() }
    }

    func flush() {
        write?.cancel(); write = nil
        if let data = try? JSONEncoder().encode(options) { defaults.set(data,forKey:DockOptions.key) }
    }

    func start() {
        guard updates.isEmpty else { return }
        let nc = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.didLaunchApplicationNotification,NSWorkspace.didTerminateApplicationNotification,
                      NSWorkspace.didActivateApplicationNotification,NSWorkspace.didUnhideApplicationNotification,
                      NSWorkspace.didHideApplicationNotification] {
            nc.publisher(for:event).receive(on:DispatchQueue.main)
                .sink { [weak self] _ in self?.updateApps() }.store(in:&updates)
        }
        for event in [NSWorkspace.didMountNotification,NSWorkspace.didUnmountNotification,
                      NSWorkspace.didDeactivateApplicationNotification] {
            nc.publisher(for:event).receive(on:DispatchQueue.main)
                .sink { [weak self] info in
                    guard let self,trash.enabled else { return }
                    if info.name == NSWorkspace.didDeactivateApplicationNotification {
                        let app = info.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                        guard app?.bundleIdentifier == "com.apple.finder" else { return }
                    }
                    trash.check()
                }.store(in:&updates)
        }
        NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
            .receive(on:DispatchQueue.main).sink { [weak self] _ in self?.updateEnergy() }.store(in:&updates)
        followIcons()
        updateApps()
        updateEnergy()
    }
    /// Another icon can come from the app itself, with an update, from the Finder, or with light and dark icons.
    private func followIcons() {
        tiles.changed = { [weak self] in self?.revision &+= 1 }
        let workspace = NSWorkspace.shared.notificationCenter
        func app(_ note:Notification) -> NSRunningApplication? { note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication }
        workspace.publisher(for:NSWorkspace.didActivateApplicationNotification).receive(on:DispatchQueue.main)
            .sink { [weak self] in self?.tiles.follow(app($0)?.bundleURL?.path) }.store(in:&updates)
        for event in [NSWorkspace.didLaunchApplicationNotification,NSWorkspace.didTerminateApplicationNotification,
                      NSWorkspace.didDeactivateApplicationNotification] {
            workspace.publisher(for:event).receive(on:DispatchQueue.main).sink { [weak self] note in
                guard let self,let app = app(note) else { return }
                if event != NSWorkspace.didDeactivateApplicationNotification { app.bundleURL.map { self.renew([$0.path]) } }
                else if app.bundleIdentifier == "com.apple.finder" { renew(Array(versions.keys)) }
            }.store(in:&updates)
        }
        workspace.publisher(for:.init("NSWorkspaceIconAppearanceConfigurationDidChangeNotification"))
            .merge(with:DistributedNotificationCenter.default().publisher(for:.init("AppleInterfaceThemeChangedNotification")),
                   NotificationCenter.default.publisher(for:.NSCalendarDayChanged))
            .debounce(for:.seconds(0.7),scheduler:DispatchQueue.main).sink { [weak self] _ in self?.tiles.look() }.store(in:&updates)
    }
    private func renew(_ paths:[String]) {
        let old = paths.filter { path in versions[path].map { $0 != DockTile.version(of:path) } == true }
        guard !old.isEmpty else { return }
        for path in old { versions[path] = nil;images[path] = nil;tiles.forget(path) }
        revision &+= 1
    }

    var batteryPowered = false
    func updateEnergy() {
        let low = ProcessInfo.processInfo.isLowPowerModeEnabled
        let value = low || (options.energy && batteryPowered)
        if batterySaver != value { batterySaver = value }
    }
    func stop() {
        updates.removeAll()
        accessoryByPath.removeAll()
        trash.use(false)
        dismissed?.cancel()
        message = nil
        images.removeAll()
        pending.removeAll()
        versions.removeAll()
        tiles.stop()
    }

    func notify(_ text: String,seconds:Double = 4) {
        message = text
        dismissed?.cancel()
        dismissed = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(seconds)) } catch { return }
            self?.message = nil
        }
    }

    func includeWindows(_ ids:Set<pid_t>) {
        guard ids != accessoryWindows else { return }
        accessoryWindows = ids
        updateApps()
    }

    /// Settings can be opened before the Dock has started. In that case the
    /// manager supplies workspace changes only for the lifetime of the sheet.
    func refreshManagedApps() {
        if updates.isEmpty { updateApps() }
    }

    private func updateApps() {
        let ws = NSWorkspace.shared
        let showAccessories = options.flag("accessories")
        var accessories = [String:NSRunningApplication]()
        let list = ws.runningApplications.filter { app in
            guard app != NSRunningApplication.current,!app.isTerminated,let url = app.bundleURL else { return false }
            if app.activationPolicy == .regular { return true }
            guard app.activationPolicy == .accessory else { return false }
            accessories[url.path] = app
            return showAccessories && accessoryWindows.contains(app.processIdentifier)
        }
        let accessoriesChanged = accessoryByPath != accessories
        accessoryByPath = accessories
        let pids = Set(list.map(\.processIdentifier))
        let front = ws.frontmostApplication?.processIdentifier ?? 0
        if front != activePID, pids.contains(front) {
            stack.removeAll { $0 == front }
            stack.insert(front,at:0)
            activePID = front
        }
        stack.removeAll { !pids.contains($0) }
        for app in list where !stack.contains(app.processIdentifier) { stack.append(app.processIdentifier) }
        let old = running.filter { pids.contains($0.processIdentifier) }
        let next = old + list.filter { !old.contains($0) }
        if running != next { running = next }
        else if accessoriesChanged { revision &+= 1 }
    }

    var mostRecent: [NSRunningApplication] {
        let index = Dictionary(running.map { ($0.processIdentifier,$0) }, uniquingKeysWith: { lhs,_ in lhs })
        return stack.compactMap { index[$0] }
    }

    func slots(_ profile: DockProfile, catalog: AppCatalog, allowLoading: Bool = true, originals:Bool = false) -> [DockSlot] {
        let byPath = Dictionary(running.compactMap { app in app.bundleURL.map { ($0.path,app) } },uniquingKeysWith:{ a,_ in a })
        let paths = Set(profile.items.filter { $0.kind == .application }.map(\.value))
        let strangers = Dictionary(running.compactMap { app in
            app.bundleURL.map { paths.contains($0.path) } == true ? nil:app.bundleIdentifier.map { ($0,app) }
        },uniquingKeysWith:{ a,_ in a })
        var matched = Set<pid_t>()
        func instance(_ path:String) -> NSRunningApplication? {
            let app = byPath[path] ?? accessoryByPath[path] ?? identifier(path).flatMap { strangers[$0] }
            if let app { matched.insert(app.processIdentifier) }
            return app
        }
        var slots: [DockSlot] = []
        if options.flag("workspaceButton",true) {
            slots.append(.init(id:"space",role:.workspace,name:profile.name,glyph:profile.symbol))
        }
        var pinned = Set(profile.items.filter { $0.kind == .application }.map(\.value))
        if options.showFinder && !pinned.contains(Self.finderPath) {
            let path = Self.finderPath
            pinned.insert(path)
            slots.append(.init(id:"finder",role:.finder,name:"Finder",glyph:"face.smiling",entry:.app(path),
                               app:byPath[path],image:icon(path,load:allowLoading) ?? catalog.icons[path] ?? byPath[path]?.icon))
        }
        for item in profile.items {
            let app = item.kind == .application ? instance(item.value) : nil
            var image: NSImage?
            if !originals,let custom = options.customIcons[item.value] { image = icon(custom,load:allowLoading,custom:true) }
            if image == nil {
                switch item.kind {
                case .application: image = icon(item.value,load:allowLoading) ?? catalog.icons[item.value] ?? app?.icon
                case .file,.folder: image = icon(item.value,load:allowLoading)
                default: break
                }
            }
            let name = item.alias.isEmpty ? app?.localizedName ?? item.label:item.alias
            let caption = item.profileLabel.map { name+" · "+$0 } ?? name
            slots.append(.init(id:item.id.uuidString,role:.item,name:caption,
                               glyph:item.glyph,entry:item,app:app,image:image))
        }
        var extra:[DockSlot] = []
        if options.showRunning {
            for app in running {
                guard let path = app.bundleURL?.path, !matched.contains(app.processIdentifier),
                      options.showsRunningApp(app.dockRunningKey), pinned.insert(path).inserted else { continue }
                let custom = originals ? nil : options.customIcons[path].flatMap { icon($0, load:allowLoading,custom:true) }
                extra.append(.init(id:"run."+path,role:.running,name:app.localizedName ?? URL(fileURLWithPath:path).lastPathComponent,
                                   glyph:"app",entry:.app(path),app:app,image:custom ?? icon(path,load:allowLoading) ?? catalog.icons[path] ?? app.icon))
            }
        }
        arrange(&slots,running:extra)
        if !originals,profile.iconPack != nil {
            for i in slots.indices {
                let slot = slots[i]
                guard let path = slot.appPath,let stamp = icons.stamp(path,profile:profile,app:slot.app) else { continue }
                slots[i].stamp = stamp
                slots[i].image = icons.photo(stamp) ?? icon(path,load:allowLoading) ?? catalog.icons[path] ?? slot.app?.icon
            }
        }
        return slots
    }

    /// Also used when projecting a drag. The set of running apps, artwork
    /// and names does not change when a pinned item moves along the row.
    func arrange(_ slots:inout [DockSlot],running extra:[DockSlot]) {
        // Optionally insert unpinned running apps before the first tool group.
        // Pinned items retain their relative order, even with manual separators.
        let split = options.flag("groupRunning") ? slots.firstIndex { $0.divider || $0.entry?.kind == .widget }:nil
        let tools = split.map { Array(slots[$0...]) } ?? []
        if let split { slots.removeSubrange(split...) }
        if !extra.isEmpty {
            if !options.flag("groupRunning") && !slots.isEmpty {
                slots.append(.init(id:"running",role:.separator,name:"",glyph:"line.vertical"))
            }
            slots.append(contentsOf:extra)
        }
        if !tools.isEmpty {
            if !tools[0].divider && !slots.isEmpty { slots.append(.init(id:"tools",role:.separator,name:"",glyph:"line.vertical")) }
            slots.append(contentsOf:tools)
        }
        if options.showAdd { slots.append(.init(id:"add",role:.add,name:tr("Додати до Dock", "Add to Dock"),glyph:"plus")) }
        if options.showTrash {
            if !slots.isEmpty && slots.last?.divider == false {
                slots.append(.init(id:"beforeTrash",role:.separator,name:"",glyph:"line.vertical"))
            }
            slots.append(.init(id:"trash",role:.trash,name:tr("Смітник", "Trash"),glyph:trashFull ? "trash.fill" : "trash",
                               image:NSImage(named:trashFull ? NSImage.trashFullName:NSImage.trashEmptyName)))
        }
    }

    /// A path alone isn't enough: Safari runs from a volume of the system and Discord from the folder of its updater, although both are in Applications.
    private func identifier(_ path:String) -> String? {
        if let known = identifiers[path] { return known.isEmpty ? nil:known }
        let id = Bundle(path:path)?.bundleIdentifier
        identifiers[path] = id ?? ""
        return id
    }
    /// Pictures here are as fine as the largest icon that the Dock shows. The ones of the other pages would be blurred.
    private var detail:Int {
        let largest = options.size*(1+(options.hover == .wave ? 0:options.magnification))
        return min(384,max(96,Int((largest*2/32).rounded(.up))*32))
    }
    private func icon(_ path: String, load: Bool, custom: Bool = false) -> NSImage? {
        let side = detail
        if side != fineness { fineness = side;pending.removeAll() }
        if !custom,load,let own = tiles.picture(path,side:side) { return own }
        let key = custom ? "custom:"+path : path
        let cached = images[key]
        if cached != nil,sides[key] == side { return cached }
        guard load, pending.insert(key).inserted else { return cached }
        Task { [weak self] in
            let (image,version) = await Task.detached(priority:.utility) {
                if custom, let image = NSImage(contentsOfFile:path) { return (AppCatalog.drawn(image,side:side),Date?.none) }
                let version = custom ? nil:DockTile.version(of:path)
                return (AppCatalog.picture(path,side:side),version)
            }.value
            guard let self,side == fineness,pending.remove(key) != nil else { return }
            if images.count >= 512 { images.removeAll(keepingCapacity:true) }
            images[key] = image
            sides[key] = side
            if let version { versions[path] = version }
            revision &+= 1
        }
        return cached
    }

    func changeProfile(_ id: UUID?, _ mutate: (inout DockProfile) -> Void) {
        guard let i = options.profiles.firstIndex(where:{ $0.id == (id ?? options.selected) }) else { return }
        var p = options.profiles[i]
        mutate(&p)
        p.sanitize()
        if p != options.profiles[i] { options.profiles[i] = p }
    }

    func edit(_ entry: UUID, profile: UUID? = nil, _ mutate: (inout DockEntry) -> Void) {
        guard options.profiles.first(where: { $0.id == (profile ?? options.selected) })?.items.contains(where: { $0.id == entry }) == true else {
            DesktopWidgets.shared.edit(entry,profile:profile,in:self,mutate)
            return
        }
        changeProfile(profile) { p in
            if let i = p.items.firstIndex(where:{ $0.id == entry }) { mutate(&p.items[i]) }
        }
    }

    func add(_ item: DockEntry, profile: UUID? = nil) {
        var added = false
        changeProfile(profile) { added = $0.add(item) }
        if !added { notify(tr("Цей елемент уже в Dock.", "This item is already in the Dock.")) }
    }

    func drop(_ urls: [URL], profile: UUID? = nil, before: UUID? = nil) {
        changeProfile(profile) { p in
            for item in urls.compactMap(DockEntry.pickedURL) { p.add(item,before:before) }
        }
    }

    func selectMembers(_ id:UUID,profile:UUID) {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = true
        picker.prompt = tr("Додати","Add")
        NSApp.activate(ignoringOtherApps:true)
        guard picker.runModal() == .OK else { return }
        edit(id,profile:profile) { item in
            guard item.kind == .group else { return }
            for url in picker.urls where !item.members.contains(url.path) { item.members.append(url.path) }
        }
    }

    func selectFiles(profile: UUID? = nil, onlyApps: Bool = false) {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = !onlyApps
        picker.canChooseFiles = true
        picker.allowsMultipleSelection = true
        picker.prompt = tr("Додати", "Add")
        if onlyApps {
            picker.directoryURL = URL(fileURLWithPath:"/Applications")
            picker.allowedContentTypes = [.application]
        }
        NSApp.activate(ignoringOtherApps:true)
        if picker.runModal() == .OK { drop(picker.urls, profile:profile) }
    }

    func appearanceChanged() { revision &+= 1 }
    func pickIcon(_ path:String,profile:UUID? = nil) {
        icons.pick(path,profile:profile ?? options.selected,store:self)
    }

    func importDock() {
        let pins = DockEntry.systemPins(UserDefaults.standard.persistentDomain(forName:"com.apple.dock") ?? [:])
        guard !pins.isEmpty else { return notify(tr("Не вдалося знайти закріплені програми.", "No pinned apps could be read.")) }
        options.importSystem(pins)
    }

    func cycle(_ direction:Int) {
        let point = NSEvent.mouseLocation
        let display = NSScreen.screens.first { $0.frame.contains(point) }
        options.cycle(by:direction,on:display?.dockKey)
    }
    func switchTo(_ profile: UUID, on screen: String? = nil) {
        guard options.profiles.contains(where: { $0.id == profile }) else { return }
        if let screen, options.locations[screen]?.profile != nil { options.locations[screen]?.profile = profile }
        else { options.selected = profile }
    }

    /// Discord runs from a folder that its next update replaces, so the Dock keeps the place where macOS finds the app.
    func keep(_ entry:DockEntry,app:NSRunningApplication?,profile:UUID) {
        let home = app?.bundleIdentifier.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier:$0) }?.path
        add(home.map(DockEntry.app) ?? entry,profile:profile)
    }

    func area(_ screen:NSScreen) -> CGRect {
        DockGeometry.area(display:screen.frame,free:screen.visibleFrame,replacing:options.enabled && options.flag("dock.system"))
    }
    /// The row as it is on this display, for the settings.
    func geometry(on screen:NSScreen,catalog:AppCatalog) -> DockGeometry {
        let key = screen.dockKey
        return DockGeometry(area:area(screen),edge:options.locations[key]?.edge ?? options.edge,size:options.size,length:options.length,
                            zoom:options.magnification,hover:options.hover,
                            spans:slots(options.profile(on:key),catalog:catalog,allowLoading:false).map(\.width))
    }

    /// Displays that show the Dock now stay chosen when people begin to choose them one by one.
    func useDisplays(_ scope:DockScreens) {
        options.useDisplays(scope,connected:NSScreen.screens.map { ($0.dockKey,$0.internalPanel) })
    }

    func open(_ item: DockEntry, app: NSRunningApplication? = nil, fresh: Bool = false, incognito: Bool = false) {
        guard item.valid, var url = item.url else { return }
        let ws = NSWorkspace.shared
        if item.kind != .application {
            if !ws.open(url) { notify(tr("Не вдалося відкрити елемент.", "Unable to open this item.")) }
            return
        }
        let browser = DockBrowser(app:url)
        let specific = item.options["profile"] != nil
        if !fresh && !incognito && !specific, let app, !app.isTerminated {
            if app.isActive && options.hideActive { app.hide(); return }
            if app.isHidden { app.unhide() }
            app.activate(options: [])
            // Activating shows nothing if the last window was closed or lies in the Dock. Opening it again asks the app for one, like the Dock of macOS does.
            if let bundle = app.bundleURL { url = bundle }
        }
        let config = NSWorkspace.OpenConfiguration()
        if browser != nil || specific {
            guard let args = browser?.arguments(item,fresh:fresh,incognito:incognito) else {
                notify(tr("Профіль недоступний. Вибери інший профіль у Dock.",
                          "Profile unavailable. Choose a profile in Dock settings.",
                          "Профиль недоступен. Выбери другой в настройках Dock."))
                if let space = options.profiles.first(where:{ $0.items.contains(where:{ $0.id == item.id }) }) {
                    options.selected = space.id;editing = item.id;displaySettings(.dockSpaces)
                }
                return
            }
            config.arguments = args
            config.createsNewApplicationInstance = !args.isEmpty
        }
        ws.openApplication(at:url,configuration:config) { [weak self] app,error in
            guard error != nil || app == nil else { return }
            Task { @MainActor in self?.notify(tr("Не вдалося запустити програму.", "Could not open the app.")) }
        }
    }
}
