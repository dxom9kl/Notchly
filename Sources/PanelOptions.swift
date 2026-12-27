import AppKit

enum ClockStyle: String, CaseIterable, Codable {
    case sky, dial, hamster, photo

    // The dial has hands instead of digits, and the hamster leaves no room for a date.
    var hasDigits: Bool { self != .dial }
    var hasDate: Bool { self != .hamster }
}

/// A part of Home. People choose what they want to see there.
enum HomeBlock: String, Codable, CaseIterable {
    case music, apps, agents, monitor, files, clipboard, clock, hamster

    /// More of them don't fit on a small display.
    static let places = 5
    /// Between two parts, with a thin line in the middle.
    static let gap: CGFloat = 41

    func width(agents: Int) -> CGFloat {
        switch self {
        case .music: 221
        case .apps: 124
        case .agents: agents > 1 ? 142 : 84
        case .monitor: 140
        case .files: 96
        case .clipboard: 132
        case .clock, .hamster: 86
        }
    }

    /// Home is never narrower than the other pages.
    static func width(of blocks: [HomeBlock], agents: Int) -> CGFloat {
        max(SectionID.contentWidth, blocks.reduce(0) { $0 + $1.width(agents: agents) } + gap * CGFloat(max(0, blocks.count - 1)) + 12)
    }
}

// Keep each section independent so a reset never touches files, notes or login items.
struct PanelOptions: Equatable {
    struct Tabs: Codable, Equatable {
        enum Style: String, Codable, CaseIterable { case glass, pearl, line }
        var style: Style = .glass
        private(set) var order = SectionID.allCases
        private(set) var hidden = Set<SectionID>()
        var showPin = true
        var labels = true
        var visible: [SectionID] { order.filter { !hidden.contains($0) } }
        var valid: Bool { order.count == SectionID.allCases.count && Set(order) == Set(SectionID.allCases) && !visible.isEmpty }

        mutating func show(_ page: SectionID, _ on: Bool) {
            if on { hidden.remove(page) }
            else if visible.count > 1 { hidden.insert(page) }
        }
        mutating func count(_ number: Int) {
            let wanted = max(1, min(order.count, number))
            while visible.count > wanted, let last = visible.last { hidden.insert(last) }
            while visible.count < wanted, let next = order.first(where: hidden.contains) { hidden.remove(next) }
        }
        mutating func shift(_ page: SectionID, by step: Int) {
            guard let i = order.firstIndex(of: page), order.indices.contains(i + step) else { return }
            order.swapAt(i, i + step)
        }
        func start(_ page: SectionID) -> SectionID {
            hidden.contains(page) ? visible.first ?? .overview : page
        }
        /// Every page once. What is missing stands behind the page that it follows for everybody else.
        static func completed(_ saved: [SectionID]) -> [SectionID] {
            var order: [SectionID] = []
            for page in saved where !order.contains(page) { order.append(page) }
            for (index, page) in SectionID.allCases.enumerated() where !order.contains(page) {
                let before = SectionID.allCases[..<index].last.flatMap(order.firstIndex(of:))
                order.insert(page, at: before.map { $0 + 1 } ?? 0)
            }
            return order
        }
    }
    struct Appearance: Codable, Equatable {
        static let sizes = 85.0 ... 130.0
        static let radii = 12.0 ... 42.0
        static let opacities = 80.0 ... 100.0
        static let shades = 0.0 ... 70.0
        var percent = 100.0
        var corner = 29.0
        var opacity = 100.0
        /// Liquid Glass instead of black, from macOS 26 on.
        var glass = true
        /// How much black is in the glass at the lower edge.
        var shade = 10.0
        var scale: CGFloat { percent / 100 }

        func size(around content: CGSize) -> CGSize {
            let panel = SectionID.panel(around: content)
            return CGSize(width: (panel.width * scale).rounded(), height: (panel.height * scale).rounded())
        }

        var valid: Bool {
            Self.sizes.contains(percent) && Self.radii.contains(corner) && Self.opacities.contains(opacity) && Self.shades.contains(shade)
        }
    }

    struct Behavior: Codable, Equatable {
        static let opening = 0.0 ... 600.0
        static let closing = 150.0 ... 1500.0
        var showsIdleNotch = true
        var hover = true
        var openMS = 160.0
        var closeMS = 420.0
        var animations = true
        var startPage: SectionID? = nil
        /// Taps of the trackpad.
        var haptics = true

        var valid: Bool { Self.opening.contains(openMS) && Self.closing.contains(closeMS) }
    }

    struct Compact: Codable, Equatable {
        static let widths = 36.0 ... 64.0
        var icons = true
        var music = true
        var wave = true
        var side = 39.0
        var airpods = true
        var power = true
        var downloads = true
        var volume = true
        var liveHamster = true

        func width(camera: CGFloat, playing: Bool, listening: Bool, downloading: Bool, agentSide: CGFloat = 0) -> CGFloat {
            let visible = icons || camera == 0 || (music && playing) || (airpods && listening) || (downloads && downloading)
            return camera + 2 * max(visible ? side : 0, agentSide) + 20
        }
    }

    struct Popups: Codable, Equatable {
        /// One destination per source. The two edges never subscribe separately.
        enum Edge: String, CaseIterable, Codable { case top, bottom }
        enum Alignment:String,CaseIterable,Codable { case left,center,right }
        struct Placement:Equatable {
            let frame:CGRect
            let source:CGRect
            let factor:CGFloat

            init(area:CGRect,tray:CGRect?,size:CGSize,scale:CGFloat,side:Alignment,joined:Bool) {
                let rail = tray ?? area
                let margin:CGFloat = 12
                let baseline = tray?.maxY ?? area.minY
                let y = baseline + (joined && tray != nil ? -1:14)
                let limit = min(max(1,area.width-2*margin)/max(1,size.width),max(1,area.maxY-y-6)/max(1,size.height))
                factor = min(scale.isFinite ? max(0.1,scale):1,limit)
                let w = max(1,ceil(size.width*factor)),h = max(1,ceil(size.height*factor))
                let room = max(0,rail.width-w)
                let pad = min(room/2,joined ? 28:16)
                let offset:CGFloat = switch side {
                case .left: pad
                case .center: room/2
                case .right: room-pad
                }
                let origin = w > rail.width ? rail.midX-w/2:rail.minX+offset
                let low = area.minX+min(margin,max(0,(area.width-w)/2))
                let x = max(low,min(origin,area.maxX-w-margin))
                frame = CGRect(x:x.rounded(),y:min(y,area.maxY-h).rounded(),width:w,height:h)
                source = CGRect(x:frame.midX-6,y:baseline-9,width:12,height:9)
            }
        }
        enum Kind: CaseIterable {
            case volume, display, keyboard, media, input, airpods, power, download, shot, agent, question

            /// The notch owns all top presentations. At the bottom an
            /// explicitly chosen monitor affects only agent-related events.
            func display(in options:Popups,agent:String?,connected:Set<String>,fallback:String) -> String {
                guard edge(in:options) == .bottom, self == .agent || self == .question,
                      let agent,connected.contains(agent) else { return fallback }
                return agent
            }
            func edge(in options: Popups) -> Edge {
                switch self {
                case .volume: options.volumeEdge
                case .display, .keyboard: options.brightnessEdge
                case .media: options.mediaEdge
                case .input: options.inputEdge
                case .agent, .question: options.agentEdge
                case .airpods, .power, .download, .shot: options.cardsEdge
                }
            }
        }
        enum Style: String, CaseIterable, Codable { case pixels, smooth, ring }
        enum Duration: String, CaseIterable, Codable {
            case brief, regular, long
            var multiplier: Double {
                switch self { case .brief: 0.65; case .regular: 1; case .long: 1.75 }
            }
        }
        var style = Style.pixels
        var duration = Duration.regular
        // The user still has to opt in to handling hardware keys in InputSafety.
        var display = true
        var keyboard = true
        var transport = true
        var inputSource = true
        /// The big cards with the hamster and the volume beside the camera.
        var illustrations = true
        var volumeEdge = Edge.top
        var brightnessEdge = Edge.top
        var agentEdge = Edge.top
        var mediaEdge = Edge.top
        var inputEdge = Edge.top
        var cardsEdge = Edge.top
        var bottomAlignment = Alignment.center
        var narrowIndicators = true
        var revealDock = false

        var hasBottomIndicators: Bool {
            volumeEdge == .bottom || brightnessEdge == .bottom || mediaEdge == .bottom || inputEdge == .bottom
        }
        var hasBottomContent: Bool { hasBottomIndicators || agentEdge == .bottom || cardsEdge == .bottom }
    }

    struct MenuBar: Codable, Equatable {
        enum Style: String, Codable, CaseIterable { case strip, grid, list }
        enum Face: String, Codable, CaseIterable { case classic, meters, rings }
        enum Trigger: String, Codable, CaseIterable { case chevron, dots, tiles }
        enum Metric: String, Codable, CaseIterable { case cpu, ram, temperature }
        var style: Style = .strip
        var face = Face.classic
        var trigger = Trigger.chevron
        private(set) var hiddenMetrics = Set<Metric>()
        var metrics: [Metric] { Metric.allCases.filter { !hiddenMetrics.contains($0) } }
        mutating func show(_ metric: Metric, _ on: Bool) {
            if on { hiddenMetrics.remove(metric) }
            else if metrics.count > 1 { hiddenMetrics.insert(metric) }
        }
        /// Moves the icons out of the menu bar.
        var hidesIcons = false
        /// Opt in to the visible Notchly microphone indicator during audio calls.
        var hideDuringMicrophone = false
        /// The default mark is the hamster. An optional system symbol can replace it.
        var icon = true
        var symbol:String?
        // The numbers take the place of hidden icons. Beside visible ones there is often no room for them.
        private var numbersAlone = true, numbersBeside = false
        /// Shows the load of the processor, memory and the temperature.
        var monitor: Bool {
            get { hidesIcons ? numbersAlone : numbersBeside }
            set { if hidesIcons { numbersAlone = newValue } else { numbersBeside = newValue } }
        }
    }

    /// The round shelf that a shake with files brings to the mouse.
    struct Bubble: Codable, Equatable {
        enum Shake: String, Codable, CaseIterable { case light, normal, strong }
        var enabled = true
        var shake = Shake.normal
        /// Files stay in the bubble after they were dragged out of it.
        var keeps = false
    }

    /// Pictures of the screen: how to take them and where they go.
    struct Shots: Codable, Equatable {
        /// ⇧⌘S for a part of the screen, with ⌥ for all of it and with ⌃ for the text on it.
        static let usual = (area: KeyCombo(1, 768), screen: KeyCombo(1, 2816), words: KeyCombo(1, 4864))
        var area = usual.area, screen = usual.screen, words = usual.words
        var copies = true
        var saves = true
        /// The path of the folder. Without one it is "Notchly" among the pictures.
        var folder: String?
        var card = true
        /// Without the tools a picture is ready as soon as the mouse is released.
        var draws = true
        var ink = Ink.red, markerInk = Ink.amber, size = Mark.Size.medium
    }

    struct Agents: Codable, Equatable {
        enum Questions: String, Codable { case off, badge, preview }
        /// Cards about limits that are almost used up, gone or back.
        var cards = true
        /// Agents that the user doesn't want to see.
        var hidden = Set<String>()
        /// Watching local session activity is separate from checking usage limits.
        var codexActivity = false
        var claudeActivity = false
        var showCompletion = true
        var questions = Questions.preview
        var sessionDetails = false
        var showProjects = true
        var showsOrigins:Bool { showProjects && questions != .badge }
        var clients = Set<String>()
        var claudeFirst = false
        var questionSound = false
        var completionSound = false
        var seconds = 3
        var duration:Int { [2,3,5,8].contains(seconds) ? seconds:3 }
        var watchesActivity: Bool { codexActivity || claudeActivity }
    }

    struct Home: Codable, Equatable {
        static let positions = 0.0 ... 100.0
        static let places = 6
        static let firstApps = [browser, "/System/Applications/Notes.app", "/System/Applications/Calendar.app"]
        /// The default one. Safari really lives deep inside the system, but everybody knows it by the link to it.
        private static var browser: String {
            let path = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://apple.com")!)?.path
            return path.flatMap { $0.hasSuffix("/Safari.app") ? nil : $0 } ?? "/Applications/Safari.app"
        }
        /// What Home shows, always in the order of the cases.
        private(set) var blocks: [HomeBlock] = [.music, .apps, .agents, .monitor, .clock]
        /// Paths of the apps on Home, in their order.
        private(set) var apps = firstApps
        var twelveHour = false
        var showDate = true
        var clock = ClockStyle.sky
        // Which part of a photo that is not square stays in the round clock.
        var photoPosition = 50.0

        var hasRoom: Bool { apps.count < Self.places }

        mutating func add(_ app: String) {
            if hasRoom && !apps.contains(app) { apps.append(app) }
        }
        mutating func remove(_ app: String) { apps.removeAll { $0 == app } }
        mutating func toggle(_ block: HomeBlock) {
            var chosen = Set(blocks)
            if chosen.remove(block) == nil { chosen.insert(block) }
            guard (1...HomeBlock.places).contains(chosen.count) else { return }
            blocks = HomeBlock.allCases.filter(chosen.contains)
        }
        /// Whoever has no AI agents gets another part in their place.
        func blocks(withAgents: Bool) -> [HomeBlock] {
            guard !withAgents, let place = blocks.firstIndex(of: .agents) else { return blocks }
            var shown = blocks
            if let other = [HomeBlock.files, .clipboard, .monitor, .apps].first(where: { !shown.contains($0) }) { shown[place] = other } else { shown.remove(at: place) }
            return shown
        }
        mutating func toggle(_ app: String) { apps.contains(app) ? remove(app) : add(app) }
        /// An app that is already on Home swaps places with the one it replaces.
        mutating func assign(_ app: String, at index: Int) {
            guard apps.indices.contains(index) else { return add(app) }
            if let other = apps.firstIndex(of: app) { apps.swapAt(other, index) } else { apps[index] = app }
        }
    }

    var appearance = Appearance()
    var behavior = Behavior()
    var compact = Compact()
    var popups = Popups()
    var home = Home()
    var menuBar = MenuBar()
    var media = MediaOptions()
    var tabs = Tabs()
    var bubble = Bubble()
    var agents = Agents()
    var shots = Shots()

    var allSystemIndicatorsEnabled: Bool {
        compact.volume && popups.display && popups.keyboard && popups.transport && popups.inputSource
    }

    mutating func enableAllSystemIndicators() {
        compact.volume = true
        popups.display = true
        popups.keyboard = true
        popups.transport = true
        popups.inputSource = true
    }

    static func load(_ defaults: UserDefaults = .standard) -> Self {
        func read<T: Decodable>(_ key: String) -> T? {
            guard let data = defaults.data(forKey: key) else { return nil }
            return try? JSONDecoder().decode(T.self, from: data)
        }
        var result = Self()
        if let value: Appearance = read("panel.appearance"), value.valid { result.appearance = value }
        if let value: Behavior = read("panel.behavior"), value.valid { result.behavior = value }
        else { result.behavior.hover = defaults.object(forKey: "hover") as? Bool ?? true }
        if let value: Compact = read("panel.compact"), Compact.widths.contains(value.side) { result.compact = value }
        else { result.compact.icons = defaults.object(forKey: "compact") as? Bool ?? true }
        if let value: Home = read("panel.home") { result.home = value }
        if let value: Popups = read("panel.popups") { result.popups = value }
        // Until 1.6.0 pinned apps were a list of their own. They become the first ones on Home.
        if !Home.hasApps(defaults.data(forKey: "panel.home")), let pinned = defaults.stringArray(forKey: "kit.favorites") {
            let old = result.home.apps
            for app in old { result.home.remove(app) }
            for app in pinned + old { result.home.add(app) }
        }
        if let value: MenuBar = read("panel.menuBar") { result.menuBar = value }
        if let value: MediaOptions = read("panel.media") { result.media = value }
        if let value: Tabs = read("panel.tabs"), value.valid { result.tabs = value }
        if let start = result.behavior.startPage, result.tabs.hidden.contains(start) { result.behavior.startPage = nil }
        if let value: Bubble = read("panel.bubble") { result.bubble = value }
        if let value: Agents = read("panel.agents") { result.agents = value }
        if let value: Shots = read("panel.shots") { result.shots = value }
        return result
    }

    func save(changesFrom old: Self, to defaults: UserDefaults = .standard) {
        func write<T: Encodable>(_ value: T, _ key: String) {
            if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
        }
        if appearance != old.appearance { write(appearance, "panel.appearance") }
        if behavior != old.behavior {
            write(behavior, "panel.behavior")
            defaults.set(behavior.hover, forKey: "hover")
        }
        if compact != old.compact {
            write(compact, "panel.compact")
            defaults.set(compact.icons, forKey: "compact")
        }
        if home != old.home { write(home, "panel.home") }
        if popups != old.popups { write(popups, "panel.popups") }
        if menuBar != old.menuBar { write(menuBar, "panel.menuBar") }
        if media != old.media { write(media, "panel.media") }
        if tabs != old.tabs { write(tabs, "panel.tabs") }
        if bubble != old.bubble { write(bubble, "panel.bubble") }
        if agents != old.agents { write(agents, "panel.agents") }
        if shots != old.shots { write(shots, "panel.shots") }
    }
}

extension PanelOptions.Popups {
    // A look that only a newer version knows must not switch anything else.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let saved = try? values.decode(Style.self, forKey: .style) { style = saved }
        if let saved = try? values.decode(Duration.self, forKey: .duration) { duration = saved }
        if let saved = try? values.decode(Bool.self, forKey: .display) { display = saved }
        if let saved = try? values.decode(Bool.self, forKey: .keyboard) { keyboard = saved }
        if let saved = try? values.decode(Bool.self, forKey: .transport) { transport = saved }
        if let saved = try? values.decode(Bool.self, forKey: .inputSource) { inputSource = saved }
        if let saved = try? values.decode(Bool.self, forKey: .illustrations) { illustrations = saved }
        if let saved = try? values.decode(Edge.self, forKey: .volumeEdge) { volumeEdge = saved }
        if let saved = try? values.decode(Edge.self, forKey: .brightnessEdge) { brightnessEdge = saved }
        if let saved = try? values.decode(Edge.self, forKey: .agentEdge) { agentEdge = saved }
        if let saved = try? values.decode(Edge.self, forKey: .mediaEdge) { mediaEdge = saved }
        if let saved = try? values.decode(Edge.self, forKey: .inputEdge) { inputEdge = saved }
        if let saved = try? values.decode(Edge.self, forKey: .cardsEdge) { cardsEdge = saved }
        if let saved = try? values.decode(Alignment.self,forKey:.bottomAlignment) { bottomAlignment = saved }
        if let saved = try? values.decode(Bool.self,forKey:.narrowIndicators) { narrowIndicators = saved }
        if let saved = try? values.decode(Bool.self,forKey:.revealDock) { revealDock = saved }
    }
}

extension PanelOptions.Shots {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let saved = try? values.decode(KeyCombo.self, forKey: .area) { area = saved }
        if let saved = try? values.decode(KeyCombo.self, forKey: .screen) { screen = saved }
        if let saved = try? values.decode(KeyCombo.self, forKey: .words) { words = saved }
        if let saved = try? values.decode(Bool.self, forKey: .copies) { copies = saved }
        if let saved = try? values.decode(Bool.self, forKey: .saves) { saves = saved }
        folder = try? values.decode(String.self, forKey: .folder)
        if let saved = try? values.decode(Bool.self, forKey: .card) { card = saved }
        if let saved = try? values.decode(Bool.self, forKey: .draws) { draws = saved }
        if let saved = try? values.decode(Ink.self, forKey: .ink) { ink = saved }
        if let saved = try? values.decode(Ink.self, forKey: .markerInk) { markerInk = saved }
        if let saved = try? values.decode(Mark.Size.self, forKey: .size) { size = saved }
    }
}

extension PanelOptions.Tabs {
    // Changing the bar's finish must not discard an earlier tab selection.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // A page that is new since then comes to its usual place, and one that only a newer version knows is left out.
        order = Self.completed(try values.decode([String].self, forKey: .order).compactMap(SectionID.init))
        hidden = Set(try values.decode([String].self, forKey: .hidden).compactMap(SectionID.init))
        if let saved = try? values.decode(Bool.self, forKey: .labels) { labels = saved }
        if let saved = try? values.decode(Bool.self, forKey: .showPin) { showPin = saved }
        if let saved = try? values.decode(Style.self, forKey: .style) { style = saved }
    }
}

// Glass, vibration, the bubble and the agents came with 1.7.0. Older settings don't mention them.
extension PanelOptions.Appearance {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        percent = try values.decode(Double.self, forKey: .percent)
        corner = try values.decode(Double.self, forKey: .corner)
        opacity = try values.decode(Double.self, forKey: .opacity)
        if let saved = try? values.decode(Bool.self, forKey: .glass) { glass = saved }
        // Added in 1.8.0.
        if let saved = try? values.decode(Double.self, forKey: .shade) { shade = saved }
    }
}

extension PanelOptions.Behavior {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let saved = try? values.decode(Bool.self,forKey:.showsIdleNotch) { showsIdleNotch = saved }
        hover = try values.decode(Bool.self, forKey: .hover)
        openMS = try values.decode(Double.self, forKey: .openMS)
        closeMS = try values.decode(Double.self, forKey: .closeMS)
        animations = try values.decode(Bool.self, forKey: .animations)
        startPage = try? values.decode(SectionID.self, forKey: .startPage)
        if let saved = try? values.decode(Bool.self, forKey: .haptics) { haptics = saved }
    }
}

extension PanelOptions.Bubble {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try values.decode(Bool.self, forKey: .enabled)
        if let saved = try? values.decode(Shake.self, forKey: .shake) { shake = saved }
        if let saved = try? values.decode(Bool.self, forKey: .keeps) { keeps = saved }
    }
}

extension PanelOptions.Agents {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        cards = try values.decode(Bool.self, forKey: .cards)
        if let saved = try? values.decode(Set<String>.self, forKey: .hidden) { hidden = saved }
        if let saved = try? values.decode(Bool.self, forKey: .codexActivity) { codexActivity = saved }
        if let saved = try? values.decode(Bool.self, forKey: .claudeActivity) { claudeActivity = saved }
        if let saved = try? values.decode(Bool.self, forKey: .showCompletion) { showCompletion = saved }
        if let saved = try? values.decode(Questions.self, forKey: .questions) { questions = saved }
        // Before project previews existed, Off and Badge only both kept hover text private.
        showProjects = (try? values.decode(Bool.self, forKey: .showProjects)) ?? (questions == .preview)
        sessionDetails = (try? values.decode(Bool.self,forKey:.sessionDetails)) ?? false
        clients = (try? values.decode(Set<String>.self,forKey:.clients)) ?? []
        claudeFirst = (try? values.decode(Bool.self,forKey:.claudeFirst)) ?? false
        questionSound = (try? values.decode(Bool.self,forKey:.questionSound)) ?? false
        completionSound = (try? values.decode(Bool.self,forKey:.completionSound)) ?? false
        seconds = (try? values.decode(Int.self,forKey:.seconds)) ?? 3
        seconds = duration
    }
}

extension PanelOptions.Compact {
    // Settings saved before 1.5.0 don't mention AirPods. That must not reset the rest.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        icons = try values.decode(Bool.self, forKey: .icons)
        music = try values.decode(Bool.self, forKey: .music)
        wave = try values.decode(Bool.self, forKey: .wave)
        side = try values.decode(Double.self, forKey: .side)
        if let saved = try? values.decode(Bool.self, forKey: .airpods) { airpods = saved }
        // Added in 1.6.0.
        if let saved = try? values.decode(Bool.self, forKey: .power) { power = saved }
        if let saved = try? values.decode(Bool.self, forKey: .downloads) { downloads = saved }
        // Added in 1.8.0.
        if let saved = try? values.decode(Bool.self, forKey: .volume) { volume = saved }
        if let saved = try? values.decode(Bool.self, forKey: .liveHamster) { liveHamster = saved }
    }
}

extension PanelOptions.MenuBar {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        hidesIcons = try values.decode(Bool.self, forKey: .hidesIcons)
        if let saved = try? values.decode(Bool.self, forKey: .hideDuringMicrophone) { hideDuringMicrophone = saved }
        icon = try values.decode(Bool.self, forKey: .icon)
        if let saved = try? values.decode(String.self,forKey:.symbol),saved.utf8.count <= 96 { symbol = saved }
        if let saved = try? values.decode(Style.self, forKey: .style) { style = saved }
        if let saved = try? values.decode(Face.self, forKey: .face) { face = saved }
        if let saved = try? values.decode(Trigger.self, forKey: .trigger) { trigger = saved }
        if let saved = try? values.decode(Set<Metric>.self, forKey: .hiddenMetrics),
           saved.count < Metric.allCases.count { hiddenMetrics = saved }
        if let saved = try? values.decode(Bool.self, forKey: .numbersAlone) { numbersAlone = saved }
        if let saved = try? values.decode(Bool.self, forKey: .numbersBeside) { numbersBeside = saved }
    }
}

extension PanelOptions.Home {
    private enum OldKeys: String, CodingKey { case tools }
    // Home had three of Notchly's own tools until 1.6.0. These apps do the same job.
    private static let successors = ["notes": "/System/Applications/Notes.app", "dates": "/System/Applications/Calendar.app",
                                     "mirror": "/System/Applications/Photo Booth.app", "web": firstApps[0]]

    /// Whether the saved settings already know the apps.
    static func hasApps(_ data: Data?) -> Bool {
        data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["apps"] is [String]
    }

    // Settings saved before 1.4.2 have no clock. A missing or unknown value must not reset the rest.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let saved = try? values.decode([String].self, forKey: .apps) {
            apps = []
            for app in saved where app.hasPrefix("/") { add(app) }
        } else if let tools = try? decoder.container(keyedBy: OldKeys.self).decode([String].self, forKey: .tools) {
            let same = tools.compactMap { Self.successors[$0] }
            // Nobody chose the tools that were there from the start.
            if !same.isEmpty, tools != ["notes", "apps", "mirror"] { apps = same }
        }
        // Added in 1.8.0.
        let known = Set(((try? values.decode([String].self, forKey: .blocks)) ?? []).compactMap(HomeBlock.init))
        if !known.isEmpty { blocks = Array(HomeBlock.allCases.filter(known.contains).prefix(HomeBlock.places)) }
        twelveHour = try values.decode(Bool.self, forKey: .twelveHour)
        showDate = try values.decode(Bool.self, forKey: .showDate)
        if let saved = try? values.decode(ClockStyle.self, forKey: .clock) { clock = saved }
        if let saved = try? values.decode(Double.self, forKey: .photoPosition), Self.positions.contains(saved) {
            photoPosition = saved
        }
    }
}

// The thumb must reach both endpoints without going beyond the visible track.
struct SliderTrack {
    let width: CGFloat
    let range: ClosedRange<Double>
    private var length: CGFloat { max(1, width - 20) }

    func position(for value: Double) -> CGFloat {
        10 + length * (value - range.lowerBound) / (range.upperBound - range.lowerBound)
    }

    func value(at position: CGFloat) -> Double {
        let fraction = min(1, max(0, (position - 10) / length))
        return (range.lowerBound + (range.upperBound - range.lowerBound) * fraction).rounded()
    }
}
