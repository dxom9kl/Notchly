import AppKit

enum StudioCommand:String,Codable,CaseIterable,Identifiable {
    case region,display,recognition,quick,previous,scroll,history,editPaste,pinPaste,clear,recordArea,recordScreen,gif
    static let capture:[Self] = [.region,.display,.recognition,.quick,.previous,.scroll]
    static let extra:[Self] = [.quick,.previous,.scroll,.history,.editPaste,.pinPaste,.clear,.recordArea,.recordScreen,.gif]
    var id:Self { self }
    var title:String {
        switch self {
        case .region:tr("Область або вікно","Area or window","Область или окно")
        case .display:tr("Увесь екран","Whole screen","Весь экран")
        case .recognition:tr("Текст і QR","Text and QR","Текст и QR")
        case .quick:tr("Швидкий знімок","Quick capture","Быстрый снимок")
        case .previous:tr("Минула область","Last area","Последняя область")
        case .scroll:tr("З прокруткою","Scroll capture","С прокруткой")
        case .history:tr("Студія та історія","Studio and history","Студия и история")
        case .editPaste:tr("Відкрити з буфера","Open from clipboard","Открыть из буфера")
        case .pinPaste:tr("Закріпити з буфера","Pin from clipboard","Закрепить из буфера")
        case .clear:tr("Очистити історію…","Clear history…","Очистить историю…")
        case .recordArea:tr("Запис області","Record area","Запись области")
        case .recordScreen:tr("Запис екрана","Record screen","Запись экрана")
        case .gif:tr("Запис GIF","Record GIF","Запись GIF")
        }
    }
    var symbol:String {
        switch self {
        case .region:"viewfinder"
        case .display:"display"
        case .recognition:"text.viewfinder"
        case .quick:"bolt.fill"
        case .previous:"arrow.counterclockwise"
        case .scroll:"scroll"
        case .history:"clock.arrow.circlepath"
        case .editPaste:"doc.on.clipboard"
        case .pinPaste:"pin"
        case .clear:"trash"
        case .recordArea:"rectangle.dashed.badge.record"
        case .recordScreen:"video.fill"
        case .gif:"photo.stack"
        }
    }
    var binding:HotKeys.Name {
        switch self {
        case .region:.area
        case .display:.screen
        case .recognition:.words
        case .quick:.photoQuick
        case .previous:.photoRepeat
        case .scroll:.photoScroll
        case .history:.studioHistory
        case .editPaste:.studioClipboard
        case .pinPaste:.studioPin
        case .clear:.studioClear
        case .recordArea:.movieArea
        case .recordScreen:.movieScreen
        case .gif:.movieGIF
        }
    }
    var recording:Bool { self == .recordArea || self == .recordScreen || self == .gif }
}

enum StudioTextResult:String,CaseIterable,Codable {
    case both,window,copy
    var title:String {
        switch self {
        case .both:tr("Вікно і буфер","Window and clipboard","Окно и буфер")
        case .window:tr("Вікно","Window")
        case .copy:tr("Буфер","Clipboard")
        }
    }
}

/// All actions from a link are parsed first. File access and screen capture are
/// initiated by the receiving app only after foreground confirmation.
enum StudioRoute:Equatable {
    case command(StudioCommand), file(String), record(UUID), translate(String), settings
    static var scheme:String {
        Bundle.main.object(forInfoDictionaryKey:"NotchlyPreview") as? Bool == true ? "notchly-studio-preview":"notchly-studio"
    }
    init?(_ url:URL,enabled:Bool,scheme:String = Self.scheme) {
        guard enabled,url.absoluteString.utf8.count < 8192,url.scheme == scheme,
              let route = url.host,url.user == nil,url.password == nil,url.port == nil,
              url.fragment == nil,url.path == "" || url.path == "/",
              let parts = URLComponents(url:url,resolvingAgainstBaseURL:false) else { return nil }
        let pairs = parts.queryItems ?? []
        if let action = ["capture":StudioCommand.region,"screen":.display,"ocr":.recognition,"quick":.quick,
                         "last":.previous,"scroll":.scroll,"history":.history,"paste":.editPaste,"pin":.pinPaste,
                         "record":.recordArea,"record-screen":.recordScreen,"gif":.gif][route],pairs.isEmpty {
            self = .command(action)
        } else if route == "settings",pairs.isEmpty {
            self = .settings
        } else if pairs.count == 1,let arg = pairs.first,let value = arg.value,!value.isEmpty {
            switch (route,arg.name) {
            case ("open","path"):
                guard value.hasPrefix("/"),!value.hasPrefix("//"),!value.hasPrefix("/net/"),
                      !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
                self = .file(value)
            case ("edit","id"):
                guard let id = UUID(uuidString:value) else { return nil }
                self = .record(id)
            case ("translate","to"):
                guard value.utf8.count <= 12,value.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "-") }) else { return nil }
                self = .translate(value)
            default:return nil
            }
        } else { return nil }
    }
}

struct StudioOptions:Codable,Equatable {
    static let key = "studio.options.2"
    var version = 1
    var format:StudioFormat = .png
    var quality:Double = 0.92
    var standard = false
    var compatible = true
    var stillName = "{name} {date} {time}"
    var movieName = "{name} {date} {time}"
    var showApp = false
    var copyPath = false
    var ask = false
    var editable = false
    var captureEditor = true
    var doubleClick = false
    var closeOnCopy = false
    var launchInEditor = true
    var text = StudioTextResult.both
    var fast = false
    var limit = 10
    var newestEdit = true
    var commands = StudioCommand.capture
    /// The quick capture has no keys at first: ⌥⌘S is Save All in Xcode and other editors, and it would stop working there.
    var bindings:[String:KeyCombo] = [StudioCommand.history.rawValue:KeyCombo(4,2816),
                                      StudioCommand.recordArea.rawValue:KeyCombo(15,2816)]
    var tools = StudioTool.allCases
    var actions = StudioAction.allCases
    var keys = [String:String]()
    var colors:[UInt32]?
    var styles = [String:StudioStyle]()
    var options = [String:String]()
    var shortcutsEnabled:Bool { flag("shortcuts",true) }
    var online = false
    var urls = false
    var delay:Int = 0
    var activeTimer:Bool { delay > 0 }
    func combo(_ command:StudioCommand) -> KeyCombo { bindings[command.rawValue] ?? .none }
    mutating func assign(_ combo:KeyCombo,to command:StudioCommand) {
        if combo.isSet {
            bindings = bindings.filter { $0.value != combo }
        }
        if StudioCommand.extra.contains(command) { bindings[command.rawValue] = combo }
    }
    func letter(_ tool:StudioTool) -> String { keys[tool.rawValue] ?? tool.key }
    mutating func rebind(_ tool:StudioTool,to key:String) {
        let value = key.lowercased()
        guard value.utf8.count == 1,let c = value.utf8.first,(97...122).contains(c) else { return }
        let old = letter(tool)
        if let other = StudioTool.allCases.first(where:{ $0 != tool && letter($0) == value }) { keys[other.rawValue] = old }
        keys[tool.rawValue] = value
    }
    func flag(_ id:String,_ fallback:Bool = false) -> Bool { options[id].map { $0 == "1" } ?? fallback }
    mutating func setFlag(_ id:String,_ next:Bool) { options[id] = next ? "1":"0" }
    func number(_ id:String,_ initial:Double,_ limits:ClosedRange<Double>) -> Double {
        guard let value = options[id].flatMap(Double.init),value.isFinite else { return initial }
        return min(limits.upperBound,max(limits.lowerBound,value))
    }
    static func read(_ data:Data?) -> Self? {
        guard let data,data.count <= 1_000_000,var next = try? JSONDecoder().decode(Self.self,from:data),
              next.version == 1,next.options.count <= 200,next.options.values.allSatisfy({ $0.utf8.count < 1024 }),
              next.styles.values.allSatisfy(\.valid),next.colors?.count ?? 0 <= 24,next.stillName.utf8.count < 512,
              next.movieName.utf8.count < 512 else { return nil }
        next.quality = min(1,max(0.05,next.quality))
        next.limit = min(50,max(-1,next.limit))
        next.delay = min(60,max(0,next.delay))
        if !next.format.supported { next.format = .png }
        var seen = Set<StudioCommand>()
        next.commands = (next.commands+StudioCommand.capture).filter { StudioCommand.capture.contains($0) && seen.insert($0).inserted }
        var seenTools = Set<StudioTool>(),seenActions = Set<StudioAction>()
        next.tools = next.tools.filter { seenTools.insert($0).inserted }
        if !seenTools.contains(.select) { next.tools.insert(.select,at:0) }
        next.actions = next.actions.filter { seenActions.insert($0).inserted }
        if !seenActions.contains(.save) { next.actions.append(.save) }
        if !seenActions.contains(.upload) && next.options["upload.hidden"] == nil { next.actions.append(.upload) }
        let requested = next.bindings
        next.bindings.removeAll()
        for slot in StudioCommand.extra {
            guard let binding = requested[slot.rawValue],binding.code <= 127,binding.modifiers <= 7936,
                  binding.modifiers & 256 != 0 || binding.modifiers & 6144 != 0 || binding.label.hasPrefix("F") && binding.code >= 90 else { continue }
            next.assign(binding,to:slot)
        }
        let requestedKeys = next.keys
        next.keys = [:]
        for t in StudioTool.allCases { if let letter = requestedKeys[t.rawValue] { next.rebind(t,to:letter) } }
        return next
    }

    var skin:StudioSkin {
        let choice = options["skin"] ?? ""
        if choice != "custom" { return StudioSkin.presets[StudioSkin.names.firstIndex(of:choice) ?? 0] }
        func color(_ field:String,_ standard:UInt32) -> UInt32 {
            guard let hex = options["skin."+field],let rgb = UInt32(hex,radix:16),rgb <= 0xffffff else { return standard }
            return rgb
        }
        let base = StudioSkin.standard
        return .init(accent:color("accent",base.accent),panel:color("panel",base.panel),canvas:color("canvas",base.canvas))
    }
    var undoIndex:Int { StudioSkin.undoLetters.firstIndex(of:options["undo"] ?? "") ?? 0 }

    static let portable:Set<String> = ["upload.hidden","shortcuts","undo","target","quick.action","quick.edit","confirm","aspect","width","height","dim","crosshair","cursor","noDesktop","noDock","loupe",
        "snap","guide","shade","thumb.corner","thumb.size","thumb.seconds","thumb.stack","thumb.fit","thumb.show",
        "scroll.auto","scroll.speed","scroll.maximum","film.fps","film.count","film.cursor","film.click","film.scale",
        "film.keystrokeStyle","film.codec","film.quality","film.start","skin","skin.accent","skin.canvas","skin.panel"]
    func backup() throws -> Data {
        var safe = self
        safe.options = safe.options.filter { Self.portable.contains($0.key) }
        safe.editable = false;safe.online = false;safe.urls = false
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        return try encoder.encode(safe)
    }
    func importing(_ data:Data) -> Self? {
        guard var next = Self.read(data) else { return nil }
        next.options = next.options.filter { Self.portable.contains($0.key) }
        next.options.merge(options.filter { !Self.portable.contains($0.key) }) { _,local in local }
        next.editable = editable;next.online = online;next.urls = urls
        return next
    }
}
