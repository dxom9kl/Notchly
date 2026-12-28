import Foundation

enum DockTheme: String, CaseIterable, Identifiable, Codable, Sendable {
    case glass = "T01", midnight = "T02", tiles = "T03", stereo = "T04"
    case dew = "T05", filament = "T06", graphite = "T07", mist = "T08", aurora = "T09"
    case clear = "T10", frost = "T11", prism = "T12", spectrum = "T13"
    case coffee = "T14", sunset = "T15", pixelNight = "T16", meadow = "T17"
    case winter = "T18", rain = "T19", reef = "T20", railway = "T21", ghoul = "T22"
    var id: String { rawValue }
    var scenic: Bool { rawValue >= "T14" }
    var pixel: Bool { self == .pixelNight || self == .meadow }
    var label: String {
        switch self {
        case .glass: tr("Скло", "Glass")
        case .midnight: tr("Чорна", "Black")
        case .tiles: "Bento"
        case .stereo: "Hi-Fi"
        case .dew: tr("Роса", "Dew")
        case .filament: tr("Нитка розжарення", "Filament")
        case .graphite: tr("Графіт", "Graphite")
        case .mist: tr("Імла", "Mist")
        case .aurora: "Lumno"
        case .clear: tr("Прозоре скло", "Clear glass")
        case .frost: tr("Матове", "Frosted")
        case .prism: tr("Товста плита", "Thick slab")
        case .spectrum: tr("Яскрава", "Vivid")
        case .coffee: "Lo-fi"
        case .sunset: "Costa Neon"
        case .pixelNight: "Pixel Night"
        case .meadow: "Pixel Meadow"
        case .winter: tr("Різдво", "Christmas")
        case .rain: tr("Неоновий дощ", "Neon Rain")
        case .reef: tr("Акваріум", "Aquarium")
        case .railway: tr("Потяг", "Train")
        case .ghoul: "ZXC Ghoul"
        }
    }
}

enum DockEdge: String, CaseIterable, Codable, Sendable {
    case left, bottom, right
    var vertical: Bool { self != .bottom }
    var title: String {
        switch self {
        case .left: tr("Ліворуч", "Left")
        case .bottom: tr("Унизу", "Bottom")
        case .right: tr("Праворуч", "Right")
        }
    }
}

enum DockScreens: String, CaseIterable, Codable, Sendable {
    case main, builtIn, external, all, custom
    var title: String {
        switch self {
        case .main: tr("Основний екран", "Main screen")
        case .builtIn: tr("Вбудований", "Built-in")
        case .external: tr("Зовнішні", "External")
        case .all: tr("Усі екрани", "All displays")
        case .custom: tr("Вибрані", "Selected")
        }
    }
}

struct DockPlacement: Equatable, Codable, Sendable {
    var edge: DockEdge?
    var profile: UUID?
    var enabled: Bool = true
}

enum DockIcons: String, CaseIterable, Codable, Sendable {
    case original, brand, lens, ink, monochrome, sorbet, amber, neon, pixel, snow, violet, ghoul
    var title: String {
        switch self {
        case .original: tr("Оригінальні", "Original")
        case .brand: tr("Кольорові", "Color")
        case .lens: tr("Скло", "Lens")
        case .ink: tr("Контур", "Outline")
        case .monochrome: tr("Моно", "Mono")
        case .sorbet: tr("Пастель", "Pastel")
        case .amber: tr("Бурштин", "Amber")
        case .neon: tr("Неон", "Neon")
        case .pixel: tr("Пікселі", "Pixels")
        case .snow: tr("Сніг", "Snow")
        case .violet: tr("Фіолетові", "Violet")
        case .ghoul: "ZXC Ghoul"
        }
    }
}

enum DockMarker: String, CaseIterable, Codable, Sendable {
    case theme, dot, dash, line, glow, windows
    var title: String {
        switch self {
        case .theme: tr("За темою", "Match theme")
        case .dot: tr("Крапка", "Dot")
        case .dash: tr("Риска", "Dash")
        case .line: tr("Лінія", "Line")
        case .glow: tr("Сяйво", "Glow")
        case .windows: tr("Кількість вікон", "Window count")
        }
    }
}

/// What icons do below the pointer. The Dock of macOS knows only the first way and calls it Magnification.
enum DockHover: String, CaseIterable, Codable, Sendable {
    case magnify, single, wave
    var title: String {
        switch self {
        case .magnify: tr("Збільшення", "Magnify", "Увеличение")
        case .single: tr("Одна іконка", "One icon", "Один значок")
        case .wave: tr("Хвиля", "Wave", "Волна")
        }
    }
    /// The room that growing icons need on both sides together, in icons. One icon alone may push the rest of the row to one side.
    var stretch: Double { self == .magnify ? 3.9:self == .single ? 2:0 }
}

enum DockPopupStyle: String, CaseIterable, Codable, Sendable {
    case spring, liquid, floating
    var title: String {
        switch self {
        case .spring: tr("Пружна", "Spring")
        case .liquid: tr("Рідина", "Liquid")
        case .floating: tr("Вікно", "Popover")
        }
    }
}

enum DockPet: String, CaseIterable, Codable, Sendable {
    case off, automatic, hamster, cat, dog, winter, drone
    var title: String {
        switch self {
        case .off: tr("Вимкнено", "Off")
        case .automatic: tr("За темою", "Match theme")
        case .hamster: tr("Хом’як", "Hamster")
        case .cat: tr("Кіт", "Cat")
        case .dog: tr("Пес", "Dog")
        case .winter: tr("Санта", "Santa")
        case .drone: tr("Дрон", "Drone")
        }
    }
    func resolved(for theme: DockTheme) -> Self {
        guard self == .automatic else { return self }
        switch theme {
        case .winter: return .winter
        case .rain: return .drone
        case .coffee: return .cat
        default: return .hamster
        }
    }
}

enum DockTemplate: String, CaseIterable, Codable, Sendable {
    case personal, work, development, design, health, study, creator, empty
    var title: String {
        switch self {
        case .personal: tr("Мій Dock", "My Dock")
        case .work: tr("Робота", "Work")
        case .development: tr("Розробка", "Development")
        case .design: tr("Дизайн", "Design")
        case .health: tr("Здоров’я", "Health")
        case .study: tr("Навчання", "Study")
        case .creator: tr("Студія", "Studio")
        case .empty: tr("Новий набір", "New workspace")
        }
    }
    var symbol: String {
        switch self {
        case .personal: "house.fill"
        case .work: "briefcase.fill"
        case .development: "chevron.left.forwardslash.chevron.right"
        case .design: "paintpalette.fill"
        case .health: "heart.fill"
        case .study: "graduationcap.fill"
        case .creator: "film.fill"
        case .empty: "square.dashed"
        }
    }
    var widgets: [DockWidget] {
        switch self {
        case .personal: [.dial, .track, .shelf, .capture]
        case .work: [.nextEvent, .tasks, .mail, .note]
        case .development: [.terminal, .agents, .cpu, .github]
        case .design: [.picker, .capture, .history, .emoji]
        case .health: [.water, .focus, .dayRing]
        case .study: [.focus, .timer, .note, .web]
        case .creator: [.voice, .capture, .history, .output]
        case .empty: []
        }
    }
    var theme: DockTheme {
        switch self {
        case .personal, .empty: .glass
        case .work: .graphite
        case .development: .pixelNight
        case .design: .aurora
        case .health: .meadow
        case .study: .coffee
        case .creator: .reef
        }
    }
}

struct DockEntry: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case application, file, folder, link, widget, divider, group }
    var id = UUID()
    var kind: Kind
    var value = ""
    var alias = ""
    var options: [String:String] = [:]
    var members: [String] = []
    var width: Double = 1
    var widget: DockWidget? { kind == .widget ? DockWidget(rawValue: value) : nil }
    var localID:String? {
        guard kind == .widget,value.hasPrefix("user.") else { return nil }
        let id = value.dropFirst(5)
        guard !id.isEmpty,id.utf8.count <= 72,!id.hasPrefix("."),id.utf8.allSatisfy({
            (48...57).contains($0) || (97...122).contains($0) || (65...90).contains($0) || [45,46,95].contains($0)
        }) else { return nil }
        return String(id)
    }
    static func widget(_ w: DockWidget) -> Self { .init(kind: .widget, value: w.rawValue) }
    static func app(_ path: String) -> Self { .init(kind: .application, value: path) }
    static func from(_ url: URL, folder: Bool = false) -> Self? {
        if url.isFileURL {
            let path = url.standardizedFileURL.path
            return .init(kind: url.pathExtension.lowercased() == "app" ? .application : (folder || url.hasDirectoryPath ? .folder : .file), value: path)
        }
        guard ["https","http"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false else { return nil }
        return .init(kind: .link, value: url.absoluteString)
    }
    var valid: Bool {
        switch kind {
        case .widget: return widget != nil || localID != nil
        case .application, .file, .folder: return value.hasPrefix("/") && !value.utf8.contains(0)
        case .link: return URL(string: value).flatMap { Self.from($0) }?.kind == .link
        case .divider, .group: return true
        }
    }
    var label: String {
        if !alias.isEmpty { return alias }
        switch kind {
        case .widget: return widget?.label ?? options["localName"] ?? localID ?? "—"
        case .application: return URL(fileURLWithPath: value).deletingPathExtension().lastPathComponent
        case .file, .folder: return URL(fileURLWithPath: value).lastPathComponent
        case .link: return URL(string: value)?.host ?? value
        case .divider: return tr("Роздільник", "Divider")
        case .group: return tr("Група", "Group")
        }
    }

    var units: CGFloat {
        if kind == .divider { return 0.24 }
        let span = widget?.span ?? (localID != nil ? CGFloat(Double(options["localWidth"] ?? "") ?? 2):1)
        // Preserve three independent transport targets even at the narrowest setting.
        let minimum: CGFloat = widget == .player || widget == .miniPlayer ? 2.95 : (widget == .track ? 2.24 : 0.75)
        return min(4, max(minimum, (span.isFinite ? span:1) * width))
    }
    var pinKey: String? {
        switch kind {
        case .application, .file, .folder, .link: kind.rawValue + ":" + value + ":" + (options["profile"] ?? "")
        default: nil
        }
    }
}

/// A catalogue tile represents a widget type. A pinned tile always addresses
/// one specific instance, even with an active search or a changed order.
struct DockGalleryTile:Identifiable {
    let widget:DockWidget
    let pinned:DockEntry?
    let count:Int
    let detail:String?
    var id:String { pinned?.id.uuidString ?? widget.id }
    var title:String {
        if detail != nil,let name = pinned?.alias,!name.isEmpty { return name }
        return widget.label
    }

    static func inDock(_ profile:DockProfile,query:String) -> [Self] {
        let counts = Dictionary(grouping:profile.items.compactMap(\.widget),by:{ $0 }).mapValues(\.count)
        var seen:[DockWidget:Int] = [:]
        return profile.items.compactMap { item -> Self? in
            guard let w = item.widget else { return nil }
            let count = counts[w] ?? 1
            seen[w,default:0] += 1
            let number = seen[w] ?? 1
            let note = ["city","zone","login","agent"].compactMap { item.options[$0] }
                .first(where:{ !$0.isEmpty })?.replacingOccurrences(of:"_",with:" ")
            let name = note ?? (item.alias.isEmpty ? nil:w.label)
            let rank = count > 1 ? "№ \(number)":nil
            let description = [name,rank].compactMap { $0 }.joined(separator:" · ")
            guard w.matches(query,extra:item.alias + " " + description) else { return nil }
            return .init(widget:w,pinned:item,count:count,detail:description.isEmpty ? nil:description)
        }
    }

    static func available(_ profile:DockProfile,group:DockGroup?,query:String) -> [Self] {
        let attached = Dictionary(grouping:profile.items.filter { $0.widget != nil },by:\.value)
        return DockWidget.allCases.compactMap { w in
            guard (group == nil || w.group == group),w.matches(query) else { return nil }
            let items = attached[w.rawValue] ?? []
            return Self(widget:w,pinned:items.first,count:items.count,detail:nil)
        }
    }
}

struct DockProfile: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var symbol: String
    var theme: DockTheme
    var icons: DockIcons = .original
    var synchronizeIcons: Bool?
    // Keep the previous workshop selection intact when trying on this complete skin.
    var ghoulIcons: Bool?
    var matchesTheme: Bool {
        get { theme == .ghoul ? ghoulIcons ?? true : synchronizeIcons ?? (icons == .original) }
        set {
            if theme == .ghoul { ghoulIcons = newValue }
            else { synchronizeIcons = newValue }
        }
    }
    var iconPack: UUID?
    var marker: DockMarker?
    var markerTint: String?
    func style(for theme:DockTheme) -> DockIcons {
        if theme == .ghoul { return (ghoulIcons ?? true) ? .ghoul : icons }
        guard synchronizeIcons ?? (icons == .original) else { return icons }
        switch theme {
        case .coffee:return .amber
        case .winter:return .snow
        case .sunset:return .neon
        case .rain:return .violet
        case .pixelNight,.meadow:return .pixel
        case .graphite:return .monochrome
        // A theme without a style of its own shows the icons as they are, not the style from before.
        default:return synchronizeIcons == true ? .original:icons
        }
    }
    var items: [DockEntry]

    init(_ template: DockTemplate = .personal, applications: [String] = []) {
        name = template.title
        symbol = template.symbol
        theme = template.theme
        items = applications.map(DockEntry.app)
        if !items.isEmpty && !template.widgets.isEmpty { items.append(.init(kind: .divider)) }
        items += template.widgets.map(DockEntry.widget)
    }

    mutating func sanitize() {
        name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        if name.isEmpty { name = DockTemplate.empty.title }
        var ids = Set<UUID>(), pins = Set<String>()
        items = items.filter { entry in
            guard entry.valid, ids.insert(entry.id).inserted else { return false }
            return entry.pinKey.map { pins.insert($0).inserted } ?? true
        }.map { entry in
            var e = entry
            e.width = e.width.isFinite ? max(0.75, min(2, e.width)) : 1
            if e.widget == .contact || e.widget == .favorites {
                var seen = Set<String>()
                e.members = Array(e.members.filter {
                    !$0.isEmpty && $0.utf8.count < 1024 && !$0.hasPrefix("/") &&
                    !$0.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) && seen.insert($0).inserted
                }.prefix(e.widget == .contact ? 1:24))
            } else {
                e.members = e.members.filter { $0.hasPrefix("/") && !$0.utf8.contains(0) }
            }
            return e
        }
    }

    @discardableResult
    mutating func add(_ item: DockEntry, before target: UUID? = nil) -> Bool {
        guard item.valid, !items.contains(where: { existing in
            item.id == existing.id || (item.pinKey != nil && item.pinKey == existing.pinKey)
        }) else { return false }
        if let target, let i = items.firstIndex(where: { $0.id == target }) { items.insert(item, at: i) }
        else { items.append(item) }
        return true
    }

    mutating func move(_ id: UUID, before target: UUID?) {
        guard target != id, let i = items.firstIndex(where: { $0.id == id }) else { return }
        if let target, !items.contains(where: { $0.id == target }) { return }
        let entry = items.remove(at: i)
        add(entry, before: target)
    }

    /// Puts the items into another order. One that isn't mentioned comes last.
    mutating func arrange(_ order: [UUID]) {
        let known = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        items = order.compactMap { known[$0] } + items.filter { !order.contains($0.id) }
    }

    mutating func step(_ id: UUID, _ by: Int) {
        guard let i = items.firstIndex(where: { $0.id == id }), items.indices.contains(i + by) else { return }
        items.swapAt(i, i + by)
    }
}

struct DockOptions: Codable, Equatable, Sendable {
    static let key = "dock.configuration.v2"
    var enabled = false
    var showRunning = true, showFinder = true, showTrash = true, showAdd = true
    /// Applies to the automatic row only. Keep names so a rule can be removed after the app quits.
    var hiddenRunningApps: [String:String] = [:]
    static func runningKey(identifier:String?,path:String) -> String {
        if let identifier, !identifier.isEmpty { return identifier }
        return path
    }

    func showsRunningApp(_ key:String) -> Bool {
        showRunning && (key == "com.apple.finder" || hiddenRunningApps[key] == nil)
    }

    mutating func setRunningIcon(_ visible:Bool,key:String,name:String) {
        guard !key.isEmpty,key != "com.apple.finder" else { return }
        hiddenRunningApps[key] = visible ? nil:name
    }

    var hideActive = false, showLabels = true, showBadges = true
    var autoHide = false, hideInFullScreen = true, immediate = false
    var energy = true
    var size: Double = 47, magnification: Double = 0.12, length: Double = 0.92
    /// The sizes that people can choose. Icons get smaller than the chosen size when the row doesn't fit,
    /// and only when even the smallest ones don't fit, the rest goes into the menu at the end.
    static let sizes = 24.0...92.0
    var hover = DockHover.magnify
    /// Nothing means that icons stay as they are.
    var hovering: DockHover? {
        get { magnification > 0 ? hover:nil }
        set {
            if let newValue {
                hover = newValue
                if magnification == 0 { magnification = preferences["lastZoom"].flatMap(Double.init).flatMap { $0.isFinite && $0 > 0 ? $0:nil } ?? 0.35 }
            } else if magnification > 0 {
                preferences["lastZoom"] = String(magnification)
                magnification = 0
            }
        }
    }
    var hoverDelay: Double = 0.35
    var edge = DockEdge.bottom
    var displays = DockScreens.main
    var locations: [String:DockPlacement] = [:]
    var marker = DockMarker.theme
    var tint: String?
    func marker(in profile:DockProfile) -> DockMarker { profile.marker ?? marker }
    func tint(in profile:DockProfile) -> String? { profile.marker == nil ? tint:profile.markerTint }
    var wantsWindowCount:Bool {
        marker(in:active) == .windows || locations.values.contains { location in
            guard let p = profiles.first(where:{ $0.id == location.profile }) else { return false }
            return marker(in:p) == .windows
        }
    }
    var pet = DockPet.automatic
    var popover = DockPopupStyle.liquid
    var agentDisplay: String?
    var customIcons: [String:String] = [:]
    var preferences: [String:String] = [:]
    func flag(_ name: String, _ fallback: Bool = false) -> Bool {
        preferences[name].map { $0 == "1" } ?? fallback
    }
    mutating func setFlag(_ name: String, _ value: Bool) {
        preferences[name] = value ? "1":"0"
    }
    var nativeMinimize:Bool {
        enabled && flag("dock.system") && flag("dock.nativeMinimize")
    }
    /// Old preview builds persisted a Dock takeover across crashes. Startup
    /// must never change the system Dock merely because the layout was saved.
    /// It does so only for somebody who asked for it, and only after a session
    /// that ended in order and left a note. The note is good for one start.
    mutating func beginSession() {
        let again = flag("dock.system.keep") && flag("dock.system") && flag("dock.system.resume")
        preferences.removeValue(forKey:"dock.system.resume")
        if !again { preferences.removeValue(forKey:"dock.system") }
    }
    mutating func endSession() {
        if flag("dock.system.keep") && flag("dock.system") { setFlag("dock.system.resume",true) }
    }
    var profiles: [DockProfile]
    var selected: UUID
    var active: DockProfile {
        get { profiles.first { $0.id == selected } ?? profiles.first ?? DockProfile() }
        set {
            if let i = profiles.firstIndex(where: { $0.id == newValue.id }) { profiles[i] = newValue }
        }
    }

    init(applications: [String] = []) {
        let profile = DockProfile(.personal, applications: applications)
        profiles = [profile]
        selected = profile.id
    }
    func profile(on screen: String) -> DockProfile {
        if let id = locations[screen]?.profile, let found = profiles.first(where: { $0.id == id }) { return found }
        return active
    }

    func shows(screen: String, main: Bool, builtIn: Bool) -> Bool {
        switch displays {
        case .all: true
        case .main: main
        case .builtIn: builtIn
        case .external: !builtIn
        case .custom: locations[screen]?.enabled ?? flag("newDisplay")
        }
    }

    /// Display UUIDs survive a change of arrangement. Only the first
    /// occurrence of a mirrored display should own a window.
    func targetDisplays(_ connected:[(key:String,builtIn:Bool)]) -> [String] {
        guard let primary = connected.first?.key else { return [] }
        var seen = Set<String>()
        let selected = connected.compactMap { display -> String? in
            guard seen.insert(display.key).inserted,
                  shows(screen:display.key,main:display.key == primary,builtIn:display.builtIn) else { return nil }
            return display.key
        }
        if displays == .custom { return selected }
        return selected.isEmpty ? [primary]:selected
    }
    mutating func useDisplays(_ scope:DockScreens,connected:[(key:String,builtIn:Bool)]) {
        if scope == .custom {
            for screen in connected where locations[screen.key] == nil {
                let visible = shows(screen:screen.key,main:connected.first?.key == screen.key,builtIn:screen.builtIn)
                locations[screen.key] = DockPlacement(enabled:visible)
            }
        }
        displays = scope
    }

    /// One import destination, even after the workspace was renamed.
    /// Reuse existing pin IDs and preserve local groups and custom entries.
    mutating func importSystem(_ pins:[DockEntry]) {
        let key = "space.imported"
        let previous = preferences[key].flatMap(UUID.init(uuidString:))
        var p = profiles.first { $0.id == previous } ?? DockProfile(.empty)
        if !profiles.contains(where:{ $0.id == p.id }) { p.name = "macOS" }
        var updated = [DockEntry]()
        var seen = Set<String>()
        let known = Dictionary(p.items.compactMap { item in item.pinKey.map { ($0,item) } },uniquingKeysWith:{ a,_ in a })
        for item in pins {
            guard item.valid,let pin = item.pinKey,seen.insert(pin).inserted else { continue }
            updated.append(known[pin] ?? item)
        }
        guard !updated.isEmpty else { return }
        for item in p.items where item.pinKey.map({ !seen.contains($0) }) ?? true { updated.append(item) }
        p.items = updated
        p.sanitize()
        if let index = profiles.firstIndex(where:{ $0.id == p.id }) { profiles[index] = p }
        else { profiles.append(p) }
        preferences[key] = p.id.uuidString
        selected = p.id
    }

    mutating func create(_ template: DockTemplate, applications: [String] = []) {
        var p = DockProfile(template, applications: applications)
        if template == .personal {
            p.items.removeAll { $0.kind == .widget }
            let home:[DockWidget] = [.weather,.track,.favorites,.yearDots]
            p.items += home.map(DockEntry.widget)
        }
        let count = profiles.filter { $0.name.hasPrefix(p.name) }.count
        if count > 0 { p.name += " \(count + 1)" }
        profiles.append(p)
        selected = p.id
    }
    mutating func duplicate() {
        var p = active
        p.id = UUID()
        p.name += tr(" · копія", " · copy")
        p.items = p.items.map { var item = $0; item.id = UUID(); return item }
        profiles.append(p)
        selected = p.id
    }
    mutating func remove(_ id: UUID) {
        guard profiles.count > 1 else { return }
        profiles.removeAll { $0.id == id }
        preferences["space.key."+id.uuidString] = nil
        if preferences["space.imported"] == id.uuidString { preferences["space.imported"] = nil }
        if selected == id { selected = profiles[0].id }
        for key in Array(locations.keys) where locations[key]?.profile == id {
            locations[key]?.profile = nil
        }
    }
    mutating func cycle(by n:Int = 1,on screen:String? = nil) {
        guard !profiles.isEmpty else { return }
        let local = screen.flatMap { locations[$0]?.profile }
        let current = profiles.firstIndex { $0.id == (local ?? selected) } ?? 0
        let next = profiles[(current + (n % profiles.count) + profiles.count) % profiles.count].id
        if let screen,local != nil { locations[screen]?.profile = next }
        else { selected = next }
    }

    mutating func sanitize() {
        size = size.isFinite ? min(Self.sizes.upperBound,max(Self.sizes.lowerBound,size)) : 52
        length = length.isFinite ? min(1,max(0.35,length)) : 0.92
        magnification = magnification.isFinite ? min(1,max(0,magnification)) : 0.38
        hoverDelay = hoverDelay.isFinite ? min(2,max(0.05,hoverDelay)) : 0.35
        var ids = Set<UUID>()
        profiles = profiles.filter { ids.insert($0.id).inserted }.map { p in var p = p; p.sanitize(); return p }
        if profiles.isEmpty { profiles = [DockProfile()] }
        if !ids.contains(selected) { selected = profiles[0].id }
        for key in Array(locations.keys) {
            if let assigned = locations[key]?.profile, !ids.contains(assigned) { locations[key]?.profile = nil }
        }
    }

    /// A bad optional setting should never throw away a person's arranged icons.
    static func decode(_ data: Data, defaults: Self = Self()) -> Self? {
        let decoder = JSONDecoder(), encoder = JSONEncoder()
        guard data.count < 8_388_608, let stored = try? JSONSerialization.jsonObject(with: data) as? [String:Any],
              let base = try? encoder.encode(defaults), var object = try? JSONSerialization.jsonObject(with: base) as? [String:Any] else { return nil }
        if let entries = stored["profiles"] as? [[String:Any]] {
            var valid: [DockProfile] = []
            for var raw in entries {
                if let items = raw["items"] as? [[String:Any]] {
                    raw["items"] = items.filter { record in
                        guard let d = try? JSONSerialization.data(withJSONObject: record) else { return false }
                        return (try? decoder.decode(DockEntry.self, from: d))?.valid == true
                    }
                }
                if let name = raw["theme"] as? String, DockTheme(rawValue: name) == nil { raw["theme"] = DockTheme.glass.rawValue }
                if let name = raw["icons"] as? String, DockIcons(rawValue: name) == nil { raw["icons"] = DockIcons.original.rawValue }
                if let id = raw["iconPack"] as? String,UUID(uuidString:id) == nil { raw["iconPack"] = nil }
                if let key = raw["marker"] as? String,DockMarker(rawValue:key) == nil { raw["marker"] = nil }
                if let d = try? JSONSerialization.data(withJSONObject: raw),
                   let profile = try? decoder.decode(DockProfile.self, from: d) { valid.append(profile) }
            }
            guard !valid.isEmpty, let encoded = try? encoder.encode(valid),
                  let profiles = try? JSONSerialization.jsonObject(with: encoded) else { return nil }
            object["profiles"] = profiles
        }
        for (key,value) in stored where key != "profiles" { object[key] = value }
        // During migration a single unknown enum value is reset independently.
        for _ in 0...stored.count {
            guard let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
            do {
                var options = try decoder.decode(Self.self, from: data)
                options.sanitize()
                return options
            } catch {
                let context: DecodingError.Context
                switch error {
                case let DecodingError.dataCorrupted(c), let DecodingError.typeMismatch(_,c),
                     let DecodingError.valueNotFound(_,c): context = c
                default: return nil
                }
                guard let key = context.codingPath.first?.stringValue,
                      key != "profiles", let fallback = try? JSONSerialization.jsonObject(with: base) as? [String:Any] else { return nil }
                object[key] = fallback[key]
            }
        }
        return nil
    }
}
