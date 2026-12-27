import Foundation
import CoreGraphics

@main
struct OptionsTests {
    static func main() {
        let domain = "NotchlyTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        precondition(PanelOptions.load(defaults) == PanelOptions())
        defaults.set(false, forKey: "hover")
        defaults.set(false, forKey: "compact")
        defaults.set("keep", forKey: "kit.notes")
        let old = PanelOptions.load(defaults)
        precondition(!old.behavior.hover && !old.compact.icons)

        for range in [PanelOptions.Appearance.sizes, PanelOptions.Appearance.radii,
                      PanelOptions.Appearance.opacities, PanelOptions.Compact.widths,
                      PanelOptions.Behavior.opening, PanelOptions.Behavior.closing] {
            for width: CGFloat in [110, 230, 290] {
                let track = SliderTrack(width: width, range: range)
                precondition(track.value(at: -100) == range.lowerBound)
                precondition(track.value(at: width + 100) == range.upperBound)
                for value in stride(from: range.lowerBound, through: range.upperBound, by: 1) {
                    precondition(track.value(at: track.position(for: value)) == value)
                }
            }
        }
        var options = old
        for percent in 85...130 {
            options.appearance.percent = Double(percent)
            func size(_ page: SectionID) -> CGSize { options.appearance.size(around: CGSize(width: SectionID.contentWidth, height: page.contentHeight)) }
            precondition(size(.music).width == (514 * Double(percent) / 100).rounded())
            precondition(size(.shelf) == size(.music) && size(.overview) == size(.music))
            for page in [SectionID.monitor, .agents, .clipboard, .apps] { precondition(size(page) == size(.prefs)) }
            precondition(size(.prefs).height > size(.music).height)
        }

        // Home shows what people choose, in its own order and at most five parts, and its width follows.
        var home = PanelOptions.Home()
        precondition(home.blocks == [.music, .apps, .agents, .monitor, .clock])
        home.toggle(HomeBlock.files)
        precondition(home.blocks.count == 5)
        home.toggle(HomeBlock.monitor)
        home.toggle(HomeBlock.files)
        precondition(home.blocks == [.music, .apps, .agents, .files, .clock])
        // Without AI agents another part takes their place, one that isn't there already.
        precondition(home.blocks(withAgents: true) == home.blocks && home.blocks(withAgents: false) == [.music, .apps, .clipboard, .files, .clock])
        precondition(PanelOptions.Home().blocks(withAgents: false) == [.music, .apps, .files, .monitor, .clock])
        for block in HomeBlock.allCases where block != .clock && home.blocks.contains(block) { home.toggle(block) }
        home.toggle(HomeBlock.clock)
        precondition(home.blocks == [.clock])
        home.toggle(.hamster)
        precondition(home.blocks == [.clock, .hamster] && HomeBlock.hamster.width(agents: 0) == 86)
        home.toggle(.hamster)
        func width(_ blocks: [HomeBlock], _ agents: Int = 2) -> CGFloat { HomeBlock.width(of: blocks, agents: agents) }
        precondition(width([.clock]) == 466 && width(PanelOptions.Home().blocks) == 889)
        precondition(width([.music, .agents, .clock], 1) < width([.music, .agents, .clock]))
        // Every valid combination fits on the smallest display, including newly added blocks.
        let blocks = HomeBlock.allCases
        for mask in 1..<(1 << blocks.count) where mask.nonzeroBitCount <= HomeBlock.places {
            let selected = blocks.indices.filter { mask & (1 << $0) != 0 }.map { blocks[$0] }
            precondition((width(selected) + 48) * 1.3 <= 1280)
        }
        precondition(options.compact.width(camera: 179, playing: false, listening: false, downloading: false) == 199)
        precondition(options.compact.width(camera: 179, playing: false, listening: false, downloading: false, agentSide: 40) == 279)
        precondition(options.compact.width(camera: 0, playing: true, listening: false, downloading: false, agentSide: 84) == 188)
        precondition(options.compact.width(camera: 179, playing: true, listening: false, downloading: false) == 277)
        precondition(options.compact.width(camera: 179, playing: false, listening: true, downloading: false) == 277)
        precondition(options.compact.width(camera: 179, playing: false, listening: false, downloading: true) == 277)
        options.compact.music = false
        options.compact.airpods = false
        options.compact.downloads = false
        precondition(options.compact.width(camera: 179, playing: true, listening: true, downloading: true) == 199)
        precondition(options.compact.width(camera: 0, playing: false, listening: false, downloading: false) == 98)
        options.behavior.startPage = .music
        options.behavior.openMS = 0
        options.behavior.hover = true
        let browser = PanelOptions.Home.firstApps[0], notes = "/System/Applications/Notes.app", calendar = "/System/Applications/Calendar.app"
        let chess = "/System/Applications/Chess.app"
        precondition(options.home.apps == [browser, notes, calendar])
        // An app from another place swaps with the old one, a new app takes its place.
        options.home.assign(calendar, at: 0)
        precondition(options.home.apps == [calendar, notes, browser])
        options.home.assign(chess, at: 2)
        options.home.assign(browser, at: 5)
        precondition(options.home.apps == [calendar, notes, chess, browser])
        options.home.add(chess)
        for number in 1...9 { options.home.add("/Applications/\(number).app") }
        precondition(options.home.apps == [calendar, notes, chess, browser, "/Applications/1.app", "/Applications/2.app"] && !options.home.hasRoom)
        options.home.toggle("/Applications/1.app")
        options.home.toggle("/Applications/3.app")
        options.home.remove(notes)
        precondition(options.home.apps == [calendar, chess, browser, "/Applications/2.app", "/Applications/3.app"])
        options.home.twelveHour = true
        options.home.clock = .photo
        options.home.photoPosition = 12
        // The numbers come and go with the hidden icons. What the user changes stays for each of the two states.
        precondition(options.menuBar == .init() && options.menuBar.icon && !options.menuBar.monitor)
        precondition(!options.menuBar.hideDuringMicrophone)
        precondition(options.menuBar.symbol == nil && options.behavior.showsIdleNotch)
        options.menuBar.symbol = "rectangle.dashed"
        options.behavior.showsIdleNotch = false
        options.menuBar.hideDuringMicrophone = true
        options.menuBar.hidesIcons = true
        precondition(options.menuBar.monitor)
        options.menuBar.hidesIcons = false
        precondition(!options.menuBar.monitor)
        options.menuBar.monitor = true
        options.menuBar.hidesIcons = true
        options.menuBar.monitor = false
        options.menuBar.hidesIcons = false
        precondition(options.menuBar.monitor)
        options.menuBar.hidesIcons = true
        precondition(!options.menuBar.monitor)
        precondition(options.menuBar.style == .strip)
        options.menuBar.style = .grid
        options.menuBar.face = .rings
        options.menuBar.trigger = .tiles
        options.menuBar.show(.ram, false)
        options.menuBar.show(.temperature, false)
        options.menuBar.show(.cpu, false)
        precondition(options.menuBar.metrics == [.cpu])
        options.menuBar.show(.temperature, true)
        precondition(options.menuBar.metrics == [.cpu, .temperature])
        options.media.youtube = false
        options.media.wave = .ribbon
        options.media.set("com.spotify.client", enabled: false)
        options.tabs.count(3)
        options.tabs.style = .pearl
        precondition(options.tabs.visible == [.overview, .shelf, .music])
        options.tabs.shift(.music, by: -1)
        options.tabs.show(.shelf, false)
        options.tabs.show(.overview, false)
        options.tabs.show(.music, false)
        precondition(options.tabs.visible == [.music] && options.tabs.start(.prefs) == .music)
        options.tabs.count(99)
        precondition(options.tabs.visible[1] == .music && options.tabs.valid)
        options.tabs.showPin = false
        options.tabs.labels = false
        options.tabs.show(.clipboard, false)
        options.appearance.glass = false
        options.appearance.shade = 35
        options.compact.volume = false
        options.compact.liveHamster = false
        options.popups = .init(style: .ring, duration: .long, display: false, keyboard: false,
                               transport: true, inputSource: true, illustrations: true,
                               volumeEdge: .bottom, brightnessEdge: .top, agentEdge: .bottom,
                               mediaEdge: .bottom, inputEdge: .top, cardsEdge: .bottom)
        options.behavior.haptics = false
        options.bubble = .init(enabled: true, shake: .strong, keeps: true)
        options.agents = .init(cards: false, hidden: ["kimi"], codexActivity: true, claudeActivity: true,
                               showCompletion: false, questions: .badge, sessionDetails:true, showProjects:false, claudeFirst:true,
                               questionSound:true,completionSound:true,seconds:5)
        options.save(changesFrom: old, to: defaults)
        precondition(defaults.bool(forKey: "hover"))
        precondition(PanelOptions.load(defaults) == options)
        // All indicators start at the top. Existing choices survive an upgrade.
        let fresh = PanelOptions()
        precondition(fresh.allSystemIndicatorsEnabled && !fresh.popups.hasBottomContent)
        let legacy = Data(#"{"display":false,"keyboard":false,"transport":false,"inputSource":false,"volumeEdge":"bottom","brightnessEdge":"bottom","agentEdge":"bottom","narrowIndicators":false}"#.utf8)
        defaults.set(legacy, forKey: "panel.popups")
        let migratedIndicators = PanelOptions.load(defaults)
        precondition(!migratedIndicators.compact.volume && !migratedIndicators.allSystemIndicatorsEnabled)
        precondition(migratedIndicators.popups == .init(display: false, keyboard: false, transport: false, inputSource: false,
                                                        volumeEdge: .bottom, brightnessEdge: .bottom, agentEdge: .bottom,
                                                        mediaEdge: .top, inputEdge: .top, cardsEdge: .top, narrowIndicators: false))
        var enabled = migratedIndicators
        enabled.enableAllSystemIndicators()
        precondition(enabled.allSystemIndicatorsEnabled && enabled.compact.volume)
        precondition(enabled.popups == .init(volumeEdge: .bottom, brightnessEdge: .bottom, agentEdge: .bottom, narrowIndicators: false))
        enabled.save(changesFrom: migratedIndicators, to: defaults)
        precondition(PanelOptions.load(defaults) == enabled)
        options.save(changesFrom: enabled, to: defaults)
        precondition(PanelOptions.load(defaults) == options)
        // A missing or unknown destination cannot reset the other choices.
        let mixed = Data(#"{"brightnessEdge":"bottom","agentEdge":"left","mediaEdge":"bottom","inputEdge":"left","cardsEdge":9,"duration":"long","inputSource":false}"#.utf8)
        let decoded = try! JSONDecoder().decode(PanelOptions.Popups.self, from: mixed)
        precondition(decoded == .init(duration: .long, inputSource: false, brightnessEdge: .bottom, mediaEdge: .bottom))
        let dockHUD = try! JSONDecoder().decode(PanelOptions.Popups.self,from:Data(#"{"bottomAlignment":"left","narrowIndicators":false,"revealDock":true}"#.utf8))
        precondition(dockHUD.bottomAlignment == .left && !dockHUD.narrowIndicators && dockHUD.revealDock)
        let encodedHUD = try! JSONEncoder().encode(dockHUD)
        let restoredHUD = try! JSONDecoder().decode(PanelOptions.Popups.self,from:encodedHUD)
        precondition(dockHUD == restoredHUD)
        let damagedHUD = try! JSONDecoder().decode(PanelOptions.Popups.self,from:Data(#"{"bottomAlignment":"other","narrowIndicators":"bad","brightnessEdge":"bottom"}"#.utf8))
        precondition(damagedHUD.bottomAlignment == .center && damagedHUD.narrowIndicators && !damagedHUD.revealDock && damagedHUD.brightnessEdge == .bottom)
        for x:CGFloat in [-2200,0,1512] {
            for width:CGFloat in [320,1024,1728] {
                let area = CGRect(x:x,y:-64,width:width,height:700)
                for fraction:CGFloat in [0.22,0.94] {
                    let rail = CGRect(x:area.midX-width*fraction*0.5,y:area.minY+4,width:width*fraction,height:58)
                    for factor:CGFloat in [0.8,1,1.4] {
                        for size in [CGSize(width:238,height:34),CGSize(width:410,height:146)] {
                            var previous = -CGFloat.infinity
                            for alignment in PanelOptions.Popups.Alignment.allCases {
                                let p = PanelOptions.Popups.Placement(area:area,tray:rail,size:size,scale:factor,side:alignment,joined:true)
                                precondition(area.contains(p.frame) && p.frame.minY == rail.maxY-1 && p.factor <= factor)
                                precondition(p.frame.minX >= previous && p.source.midX == p.frame.midX)
                                previous = p.frame.minX
                                let alone = PanelOptions.Popups.Placement(area:area,tray:nil,size:size,scale:factor,side:alignment,joined:false)
                                precondition(area.contains(alone.frame) && alone.frame.minY == area.minY+14)
                            }
                        }
                    }
                }
            }
        }
        // Each of the 64 layouts has a single destination for every card,
        // and the settings survive a relaunch independently of feature switches.
        for mask in 0..<64 {
            typealias Popups = PanelOptions.Popups
            let positions = Popups(volumeEdge: mask & 1 != 0 ? .bottom : .top,
                                   brightnessEdge: mask & 2 != 0 ? .bottom : .top,
                                   agentEdge: mask & 4 != 0 ? .bottom : .top,
                                   mediaEdge: mask & 8 != 0 ? .bottom : .top,
                                   inputEdge: mask & 16 != 0 ? .bottom : .top,
                                   cardsEdge: mask & 32 != 0 ? .bottom : .top)
            let data = try! JSONEncoder().encode(positions)
            let roundTrip = try! JSONDecoder().decode(Popups.self, from: data)
            precondition(roundTrip == positions)
            precondition(roundTrip.hasBottomContent == (mask != 0))
            precondition(roundTrip.hasBottomIndicators == (mask & (1 | 2 | 8 | 16) != 0))
            for kind in Popups.Kind.allCases {
                let alternate = (kind == .agent || kind == .question) && mask & 4 != 0
                precondition(kind.display(in:roundTrip,agent:"B",connected:["A","B"],fallback:"A") == (alternate ? "B":"A"))
                precondition(kind.display(in:roundTrip,agent:"B",connected:["A"],fallback:"A") == "A")
                precondition(kind.display(in:roundTrip,agent:nil,connected:["A","B"],fallback:"A") == "A")
                let atBottom = (mask & 1 != 0 && kind == .volume)
                    || (mask & 2 != 0 && [.display, .keyboard].contains(kind))
                    || (mask & 4 != 0 && [.agent, .question].contains(kind))
                    || (mask & 8 != 0 && kind == .media)
                    || (mask & 16 != 0 && kind == .input)
                    || (mask & 32 != 0 && [.airpods, .power, .download, .shot].contains(kind))
                precondition(kind.edge(in: roundTrip) == (atBottom ? .bottom : .top))
            }
        }
        precondition(fresh.popups.illustrations && fresh.compact.volume && fresh.media.otherApps && fresh.media.allApps && !fresh.media.filtersSites)
        precondition(!fresh.agents.watchesActivity && !fresh.menuBar.hidesIcons)
        precondition(fresh.tabs.visible == SectionID.allCases && fresh.tabs.valid)
        precondition(fresh.agents.showProjects && fresh.agents.showsOrigins)
        precondition(!PanelOptions.Agents(questions: .badge).showsOrigins)
        precondition(!PanelOptions.Agents(showProjects: false).showsOrigins)
        for mode in ["off", "badge", "preview"] {
            let old = Data(#"{"cards":true,"questions":"\#(mode)"}"#.utf8)
            let migrated = try! JSONDecoder().decode(PanelOptions.Agents.self, from: old)
            precondition(migrated.showProjects == (mode == "preview"))
            precondition(migrated.showsOrigins == (mode == "preview"))
        }
        let explicit = Data(#"{"cards":true,"questions":"off","showProjects":true}"#.utf8)
        let optedIn = try! JSONDecoder().decode(PanelOptions.Agents.self, from: explicit)
        precondition(optedIn.showsOrigins)
        precondition(!fresh.agents.sessionDetails && !fresh.agents.claudeFirst && !fresh.agents.questionSound && !fresh.agents.completionSound)
        precondition(fresh.agents.duration == 3 && PanelOptions.Agents(seconds:-90).duration == 3)
        precondition(fresh.agents.questions == .preview && fresh.compact.liveHamster)
        // A look of a newer version doesn't reset the other choices.
        for (key, saved) in [("panel.popups", #"{"style":"cloud","duration":"long","display":true,"illustrations":false}"#), ("panel.media", #"{"youtube":false,"allApps":true,"exceptions":["com.spotify.client"],"wave":"tide"}"#)] {
            let kept = defaults.data(forKey: key)!
            defaults.set(Data(saved.utf8), forKey: key)
            var expected = options
            if key == "panel.popups" { expected.popups = .init(duration: .long, display: true, illustrations: false) } else { expected.media.wave = .aurora }
            precondition(PanelOptions.load(defaults) == expected)
            defaults.set(kept, forKey: key)
        }
        // Earlier builds stored the same hidden tabs, order and menu choices without styling.
        for (key, added) in [("panel.menuBar", ["face", "trigger", "hiddenMetrics", "hideDuringMicrophone"]), ("panel.tabs", ["style"])] {
            let saved = defaults.data(forKey: key)!
            var old = try! JSONSerialization.jsonObject(with: saved) as! [String: Any]
            for name in added { old.removeValue(forKey: name) }
            defaults.set(try! JSONSerialization.data(withJSONObject: old), forKey: key)
            var expected = options
            if key == "panel.tabs" { expected.tabs.style = .glass }
            else {
                expected.menuBar.face = .classic
                expected.menuBar.trigger = .chevron
                expected.menuBar.hideDuringMicrophone = false
                expected.menuBar.show(.ram, true)
            }
            precondition(PanelOptions.load(defaults) == expected)
            defaults.set(saved, forKey: key)
        }

        for damaged in [#"{"percent":0,"corner":3,"opacity":30}"#, #"{"percent":100,"corner":29,"opacity":100,"glass":true,"shade":500}"#] {
            defaults.set(Data(damaged.utf8), forKey: "panel.appearance")
            options.appearance = .init()
            precondition(PanelOptions.load(defaults) == options)
        }
        defaults.set(Data(#"{"apps":7,"showDate":"no"}"#.utf8), forKey: "panel.home")
        options.home = .init()
        precondition(PanelOptions.load(defaults) == options)
        defaults.set(Data(#"{"hidesIcons":1}"#.utf8), forKey: "panel.menuBar")
        options.menuBar = .init()
        precondition(PanelOptions.load(defaults) == options)

        // Settings from 1.6.1 don't mention glass, vibration, the bubble and the agents, those from 1.7.0 the shade of the glass and the volume.
        options.bubble = .init()
        options.agents = .init()
        defaults.set(Data(#"{"cards":false,"hidden":["kimi"]}"#.utf8), forKey: "panel.agents")
        let migrated = PanelOptions.load(defaults).agents
        precondition(migrated == .init(cards: false, hidden: ["kimi"]) && !migrated.watchesActivity && migrated.showCompletion)
        for (bubble, agents) in [(nil, nil), (#"{"enabled":7}"#, #"{"hidden":[]}"#), (#"{"enabled":true,"shake":"wild","keeps":"no"}"#, #"{"cards":true,"hidden":5}"#)] as [(String?, String?)] {
            defaults.set(bubble.map { Data($0.utf8) }, forKey: "panel.bubble")
            defaults.set(agents.map { Data($0.utf8) }, forKey: "panel.agents")
            precondition(PanelOptions.load(defaults) == options)
        }
        defaults.set(Data(#"{"percent":115,"corner":20,"opacity":90}"#.utf8), forKey: "panel.appearance")
        defaults.set(Data(#"{"hover":true,"openMS":200,"closeMS":500,"animations":false,"startPage":"A page of a newer version"}"#.utf8), forKey: "panel.behavior")
        options.appearance = .init(percent: 115, corner: 20, opacity: 90)
        options.behavior = .init(hover: true, openMS: 200, closeMS: 500, animations: false)
        precondition(PanelOptions.load(defaults) == options && options.appearance.glass && options.appearance.shade == 10 && options.behavior.haptics)

        // Parts that a newer version knows are left out, and nothing at all is the usual Home.
        for (saved, blocks) in [(#"["clock","music","weather"]"#, [HomeBlock.music, .clock]), (#"["hamster","music"]"#, [.music, .hamster]),
                                ("[]", PanelOptions.Home().blocks), ("7", PanelOptions.Home().blocks),
                                (#"["clock","clipboard","files","monitor","agents","apps","music"]"#, [.music, .apps, .agents, .monitor, .files])] {
            defaults.set(Data(#"{"apps":["/Applications/Chess.app"],"twelveHour":true,"showDate":false,"blocks":\#(saved)}"#.utf8), forKey: "panel.home")
            let home = PanelOptions.load(defaults).home
            precondition(home.blocks == blocks && home.twelveHour && home.apps == ["/Applications/Chess.app"])
        }
        defaults.removeObject(forKey: "panel.home")

        // Settings from 1.4.2 don't mention AirPods, those from 1.5.0 the charger and downloads. That must not reset the rest.
        options.compact = .init()
        options.compact.icons = false
        options.compact.side = 50
        for extra in ["", #","airpods":7"#, #","airpods":true,"power":"on""#] {
            defaults.set(Data(#"{"icons":false,"music":true,"wave":true,"side":50\#(extra)}"#.utf8), forKey: "panel.compact")
            precondition(PanelOptions.load(defaults) == options)
        }
        precondition(options.compact.airpods && options.compact.power && options.compact.downloads && options.compact.volume)

        // Settings from 1.4.1 have no clock. An unknown clock or position must not reset the shortcuts either.
        options.home.showDate = false
        for extra in ["", #","clock":"sundial","photoPosition":140"#, #","clock":7,"photoPosition":"left""#] {
            defaults.set(Data(#"{"tools":["notes","apps","mirror"],"twelveHour":false,"showDate":false\#(extra)}"#.utf8), forKey: "panel.home")
            precondition(PanelOptions.load(defaults) == options)
        }

        // Until 1.6.0 Home had Notchly's own tools. Chosen ones become apps, the first three were nobody's choice.
        func apps(_ saved: String) -> [String] {
            defaults.set(Data(#"{\#(saved),"twelveHour":false,"showDate":false}"#.utf8), forKey: "panel.home")
            return PanelOptions.load(defaults).home.apps
        }
        precondition(apps(#""tools":["dates","water","notes"]"#) == [calendar, notes])
        precondition(apps(#""tools":["water","timer","apps"]"#) == options.home.apps)
        // Pinned apps come first, once. The new list replaces them as soon as it is saved.
        defaults.set(["/Applications/My.app", notes], forKey: "kit.favorites")
        precondition(apps(#""tools":["notes","apps","mirror"]"#) == ["/Applications/My.app", notes, browser, calendar])
        precondition(apps(#""apps":[]"#) == [])
        precondition(apps(#""apps":["Notes.app","\#(notes)","\#(notes)"]"#) == [notes])
        precondition(options.home.clock == .sky && options.home.photoPosition == 50)
        precondition(ClockStyle.allCases.map(\.rawValue) == ["sky", "dial", "hamster", "photo"])
        precondition(defaults.string(forKey: "kit.notes") == "keep")
        print("PASS — migration, live slider positions, panel geometry, apps on Home, clock choice, menu bar, compact switches, persistence and invalid values")
    }
}
