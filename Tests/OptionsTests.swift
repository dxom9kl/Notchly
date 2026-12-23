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
            let size = options.appearance.size(for: .overview)
            precondition(size.width == (514 * Double(percent) / 100).rounded())
            precondition(options.appearance.size(for: .music) == size)
            precondition(options.appearance.size(for: .shelf) == size)
            for page in [SectionID.monitor, .agents, .clipboard, .apps] {
                precondition(options.appearance.size(for: page) == options.appearance.size(for: .prefs))
            }
            precondition(options.appearance.size(for: .prefs).height > size.height)
        }
        precondition(options.compact.width(camera: 179, playing: false, listening: false, downloading: false) == 199)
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
        options.appearance.glass = false
        options.appearance.shade = 35
        options.compact.volume = false
        options.behavior.haptics = false
        options.bubble = .init(enabled: true, shake: .strong, keeps: true)
        options.agents = .init(cards: false, hidden: ["kimi"])
        options.save(changesFrom: old, to: defaults)
        precondition(defaults.bool(forKey: "hover"))
        precondition(PanelOptions.load(defaults) == options)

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
