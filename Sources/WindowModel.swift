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
        case .stage: "rectangle.bottomthird.inset.filled"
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
    var detail:String {
        guard !hidden,!minimized,current,number != nil else { return status }
        if name != application { return application }
        if frame.width > 0,frame.height > 0,frame.width.isFinite,frame.height.isFinite,
           frame.width < 1_000_000,frame.height < 1_000_000 {
            return "\(Int(frame.width.rounded())) × \(Int(frame.height.rounded()))"
        }
        return tr("Вікно","Window","Окно")
    }
    struct Candidate { var title: String; var frame: CGRect; var minimized: Bool; var number: UInt32? = nil }
    // Public AX elements lack a window number. Never guess between ambiguous
    // windows for destructive actions, even if they belong to the same app.
    func match(_ candidates:[Candidate], allowSingle:Bool) -> Int? {
        // The number is certain. Titles are not: browsers add their name to the one for Accessibility, and terminals change it all the time.
        if let number,!candidates.isEmpty,candidates.allSatisfy({ $0.number != nil }) { return candidates.firstIndex { $0.number == number } }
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
        // Some messengers keep only the last two digits of a number above 999, like “..94”.
        if value.hasPrefix(".."),value.count > 2,value.dropFirst(2).allSatisfy(\.isNumber) { return "99+" }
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

/// Fold repeats into the first selection while the window list is loading.
/// The first step has special semantics when the active app is filtered out.
struct WindowStart {
    let direction:Int
    let started:TimeInterval
    var extra = 0
    func apply(to nav:inout WindowNavigator,from pid:Int32?) {
        nav.start(from:pid,direction:direction)
        if extra != 0 { nav.step(extra) }
    }
    func remaining(at now:TimeInterval) -> TimeInterval { max(0,0.105-(now-started)) }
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
    /// Wrap within each column. In a partial last row, skipping from
    /// index 2 to index 5 modulo 4 would unexpectedly jump to column 2.
    mutating func vertical(_ delta:Int,columns:Int) {
        let n = matches.count
        guard columns > 1,n > 0 else { step(delta);return }
        let column = position % columns
        let rows = (n-1-column)/columns + 1
        guard rows > 0 else { return }
        position = column + columns*((position/columns + delta % rows + rows) % rows)
    }
    mutating func replaceWindows(_ next:[DesktopWindow]) {
        let id = selection?.id
        windows = next
        let filtered = matches
        position = filtered.firstIndex { $0.id == id } ?? max(0,min(position,filtered.count-1))
    }
    /// A quick tap begins at the first surviving window for the current
    /// app. If it was excluded by the filter, the first match is next.
    mutating func start(from pid:Int32?,direction:Int) {
        if let pid,let i = matches.firstIndex(where:{ $0.pid == pid }) {
            select(i)
            step(direction)
        } else if direction < 0 { step(-1) }
    }

    var neighbors: [Int] {
        let count = matches.count
        let left = max(0,min(position-2,count-5))
        return Array(left..<min(count,left+5))
    }
}

/// Decode commands only while the switcher panel is key. In the list,
/// bare letters belong to search, including W, M and Q.
enum WindowKeystroke:Equatable {
    case step(Int),vertical(Int),select(Int),accept,dismiss,insert(String),erase,close,minimize,quit,ignore,pass
    static func resolve(code:UInt16,key:String,characters:String?,list:Bool,shift:Bool,
                        repeating:Bool,count:Int) -> Self {
        switch code {
        case 53: return .dismiss
        case 36,76: return .accept
        case 123: return .step(-1)
        case 124: return .step(1)
        case 125: return .vertical(1)
        case 126: return .vertical(-1)
        case 48: return .step(shift ? -1:1)
        case 51 where list: return .erase
        default: break
        }
        if list,!shift,let number = Int(key),number > 0,number <= 9,number <= count {
            return repeating ? .ignore:.select(number-1)
        }
        if !list || shift {
            switch key {
            case "W": return repeating ? .ignore:.close
            case "Q": return repeating ? .ignore:.quit
            case "M": return repeating ? .ignore:.minimize
            default: break
            }
        }
        if list,let chars = characters,!chars.isEmpty,
           !chars.unicodeScalars.contains(where:{ CharacterSet.controlCharacters.contains($0) || (0xf700...0xf8ff).contains($0.value) }) {
            return .insert(chars)
        }
        return .pass
    }
}

/// One request may be in several SwiftUI cards. Queue visible cards, evict
/// the least recently displayed image, and bound concurrent screenshots.
struct PreviewDemand {
    private let concurrency:Int
    private let limit:Int
    private(set) var waiting = [UInt32]()
    private(set) var loading = Set<UInt32>()
    private(set) var recent = [UInt32]()
    private var visible = [UInt32:Int]()
    init(concurrency:Int = 2,limit:Int = 18) {
        self.concurrency = max(1,concurrency)
        self.limit = max(1,limit)
    }
    mutating func show(_ id:UInt32) {
        visible[id,default:0] += 1
        if let i = recent.firstIndex(of:id) {
            recent.remove(at:i);recent.append(id)
        } else if !loading.contains(id) && !waiting.contains(id) { waiting.append(id) }
    }
    mutating func hide(_ id:UInt32) {
        if let n = visible[id],n > 1 { visible[id] = n-1;return }
        visible[id] = nil
        waiting.removeAll { $0 == id }
    }
    mutating func next() -> UInt32? {
        guard loading.count < concurrency,!waiting.isEmpty else { return nil }
        let id = waiting.removeFirst()
        loading.insert(id)
        return id
    }
    func wanted(_ id:UInt32) -> Bool { visible[id] != nil }
    mutating func finish(_ id:UInt32,received:Bool) -> UInt32? {
        guard loading.remove(id) != nil,received,wanted(id) else { return nil }
        recent.append(id)
        if recent.count <= limit { return nil }
        if let expired = recent.firstIndex(where:{ !wanted($0) }) { return recent.remove(at:expired) }
        return recent.removeFirst()
    }
    mutating func reset() {
        waiting = [];loading = [];recent = [];visible = [:]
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
        same = bool("same")
        workspaces = bool("workspaces")
        thumbnails = bool("thumbnails")
        presentation = WindowPresentation(rawValue:values["windows.style"] ?? "") ?? .grid
        motion = WindowEntryMotion(rawValue:values["windows.motion"] ?? "") ?? .rise
        emphasis = WindowEmphasis(rawValue:values["windows.emphasis"] ?? "") ?? .border
        fly = bool("fly",true)
        // Preserve the user's preview effect, but never overlay a second
        // animation when macOS is responsible for the matched Dock row.
        let native = values["dock.system"] == "1" && values["dock.nativeMinimize"] == "1"
        minimize = native ? .system : WindowMinimize(rawValue:values["windows.minimize"] ?? "") ?? .system
        filter = WindowFilter(currentSpace:bool("space"),currentDisplay:bool("display"),
                              minimized:bool("minimized",true),hidden:bool("hidden",true),
                              noWindows:bool("apps",true),alphabetical:bool("alpha"))
    }
}
