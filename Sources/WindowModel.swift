import Foundation
import CoreGraphics

enum WindowPresentation: String, CaseIterable, Sendable {
    case grid, ribbon, stage, dock, fan, list
    var label: String {
        switch self {
        case .grid: tr("Сітка","Grid")
        case .ribbon: tr("Стрічка","Ribbon")
        case .stage: tr("Сцена","Stage")
        case .dock: tr("Від Dock","From Dock","Из Dock")
        case .fan: tr("Віяло","Fan")
        case .list: tr("Список","List")
        }
    }
    var glyph: String {
        switch self {
        case .grid: "square.grid.3x2.fill"
        case .ribbon: "rectangle.3.group"
        case .stage: "rectangle.inset.filled.bottomthird"
        case .dock: "dock.rectangle"
        case .fan: "rectangle.stack"
        case .list: "list.bullet"
        }
    }
    var size: CGSize {
        switch self {
        case .grid: .init(width:738,height:480)
        case .ribbon: .init(width:816,height:315)
        case .stage: .init(width:644,height:503)
        case .dock: .init(width:610,height:250)
        case .fan: .init(width:756,height:382)
        case .list: .init(width:550,height:474)
        }
    }
    var columns: Int { self == .grid ? 3:1 }
}

struct DesktopWindow: Identifiable, Equatable, Sendable {
    let pid: Int32
    var number: UInt32?
    var title: String
    var application: String
    var frame: CGRect
    var hidden = false
    var minimized = false
    var current = true
    var id: String { "\(pid)." + (number.map(String.init) ?? "app") }
    var name: String { title.isEmpty ? application:title }
    var status: String {
        if hidden { return tr("Приховано","Hidden") }
        if minimized { return tr("Згорнуто","Minimized") }
        if !current { return tr("Інший простір","Other space") }
        return number == nil ? tr("Програма","Application"):application
    }
    struct Candidate { var title: String; var frame: CGRect; var minimized: Bool }
    // Public AX elements lack a window number. Never guess between ambiguous
    // windows for destructive actions, even if they belong to the same app.
    func match(_ candidates:[Candidate], allowSingle:Bool) -> Int? {
        let ratings = candidates.enumerated().compactMap { i,c -> (index:Int,score:Int)? in
            let equalTitle = !title.isEmpty && c.title == title
            let close = abs(c.frame.minX-frame.minX) < 3 && abs(c.frame.minY-frame.minY) < 3 &&
                abs(c.frame.width-frame.width) < 3 && abs(c.frame.height-frame.height) < 3
            if !equalTitle && !close { return nil }
            if !title.isEmpty && !c.title.isEmpty && !equalTitle && !allowSingle { return nil }
            return (i,(equalTitle ? 5:0)+(close ? 4:0)+(c.minimized == minimized ? 1:0))
        }.sorted { $0.score > $1.score }
        guard let top = ratings.first else { return allowSingle && candidates.count == 1 ? 0:nil }
        if ratings.count > 1 && ratings[1].score == top.score { return nil }
        return top.index
    }
}

enum DockStatusBadge {
    static func display(_ text:String) -> String? {
        let value = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if value == "•" { return value }
        let chars = value.hasSuffix("+") ? value.dropLast():value[...]
        guard !chars.isEmpty,chars.allSatisfy({$0.isNumber}) else { return nil }
        if let count = Int(chars) {
            if count == 0 { return nil }
            if count <= 99 { return value.hasSuffix("+") ? "\(count)+":String(count) }
        }
        return "99+"
    }
}

struct WindowFilter: Equatable, Sendable {
    var currentSpace = false
    var currentDisplay = false
    var minimized = true
    var hidden = true
    var noWindows = true
    var alphabetical = false

    func apply(_ windows:[DesktopWindow],screen:CGRect,pid:Int32? = nil) -> [DesktopWindow] {
        var seen = Set<String>()
        let kept = windows.filter { item in
            if let pid, item.pid != pid { return false }
            if item.number == nil && !noWindows { return false }
            if item.hidden && !hidden || item.minimized && !minimized { return false }
            if item.number != nil {
                if currentSpace && !item.current && !item.minimized && !item.hidden { return false }
                if currentDisplay && !item.frame.intersects(screen) { return false }
            }
            return seen.insert(item.id).inserted
        }
        guard alphabetical else { return kept }
        return kept.sorted {
            let order = $0.application.localizedStandardCompare($1.application)
            return order == .orderedSame ? $0.name.localizedStandardCompare($1.name) == .orderedAscending:order == .orderedAscending
        }
    }
}

struct WindowNavigator: Equatable {
    var windows: [DesktopWindow]
    private(set) var position = 0
    var search = "" { didSet { if search != oldValue { position = 0 } } }
    var matches: [DesktopWindow] {
        let pieces = search.split(whereSeparator:\.isWhitespace)
        guard !pieces.isEmpty else { return windows }
        return windows.filter { window in
            let value = window.application+" "+window.name
            return pieces.allSatisfy { value.localizedCaseInsensitiveContains(String($0)) }
        }
    }
    var selection: DesktopWindow? {
        let list = matches
        return list.indices.contains(position) ? list[position]:nil
    }
    mutating func select(_ index:Int) {
        if matches.indices.contains(index) { position = index }
    }
    mutating func step(_ amount:Int) {
        let n = matches.count
        if n > 0 { position = (position+(amount%n)+n)%n }
        else { position = 0 }
    }
    mutating func remove(_ id:String, quitting:Int32? = nil) {
        let keep = selection?.id
        windows.removeAll { $0.id == id || $0.pid == quitting }
        let flat = matches
        position = flat.firstIndex { $0.id == keep } ?? max(0,min(position,flat.count-1))
    }
    var neighbors: [Int] {
        let count = matches.count
        let left = max(0,min(position-2,count-5))
        return Array(left..<min(count,left+5))
    }
}

enum WindowEntryMotion: String, CaseIterable { case fade, rise, focus, instant }
enum WindowEmphasis: String, CaseIterable { case border, scale, glow }
enum WindowMinimize: String, CaseIterable { case system, genie, softGenie, funnel, scale }

struct WindowPreferences: Equatable {
    var enabled: Bool, command: Bool, same: Bool, workspaces: Bool
    var thumbnails: Bool
    var presentation: WindowPresentation
    var motion: WindowEntryMotion
    var emphasis: WindowEmphasis
    var fly: Bool
    var minimize: WindowMinimize
    var filter: WindowFilter

    init(_ values:[String:String]) {
        func bool(_ key:String, _ fallback:Bool = false) -> Bool { values["windows."+key].map { $0 == "1" } ?? fallback }
        enabled = bool("switcher")
        command = bool("command")
        same = bool("same",true)
        workspaces = bool("workspaces")
        thumbnails = bool("thumbnails")
        presentation = WindowPresentation(rawValue:values["windows.style"] ?? "") ?? .grid
        motion = WindowEntryMotion(rawValue:values["windows.motion"] ?? "") ?? .rise
        emphasis = WindowEmphasis(rawValue:values["windows.emphasis"] ?? "") ?? .border
        fly = bool("fly",true)
        minimize = WindowMinimize(rawValue:values["windows.minimize"] ?? "") ?? .system
        filter = WindowFilter(currentSpace:bool("space"),currentDisplay:bool("display"),
                              minimized:bool("minimized",true),hidden:bool("hidden",true),
                              noWindows:bool("apps",true),alphabetical:bool("alpha"))
    }
}
