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
            precondition(options.appearance.size(for: .prefs) == options.appearance.size(for: .tools))
            precondition(options.appearance.size(for: .tools).height > size.height)
        }
        precondition(options.compact.width(camera: 179, playing: false, listening: false) == 199)
        precondition(options.compact.width(camera: 179, playing: true, listening: false) == 277)
        precondition(options.compact.width(camera: 179, playing: false, listening: true) == 277)
        options.compact.music = false
        options.compact.airpods = false
        precondition(options.compact.width(camera: 179, playing: true, listening: true) == 199)
        precondition(options.compact.width(camera: 0, playing: false, listening: false) == 98)
        options.behavior.startPage = .music
        options.behavior.openMS = 0
        options.behavior.hover = true
        options.home.assign(.mirror, at: 0)
        precondition(options.home.tools == [.mirror, .apps, .notes])
        options.home.assign(.water, at: 2)
        precondition(options.home.tools == [.mirror, .apps, .water])
        options.home.twelveHour = true
        options.home.clock = .photo
        options.home.photoPosition = 12
        options.save(changesFrom: old, to: defaults)
        precondition(defaults.bool(forKey: "hover"))
        precondition(PanelOptions.load(defaults) == options)

        defaults.set(Data(#"{"percent":0,"corner":3,"opacity":30}"#.utf8), forKey: "panel.appearance")
        options.appearance = .init()
        precondition(PanelOptions.load(defaults) == options)
        defaults.set(Data(#"{"tools":["notes"],"twelveHour":true,"showDate":false}"#.utf8), forKey: "panel.home")
        options.home = .init()
        precondition(PanelOptions.load(defaults) == options)

        // Settings from 1.4.2 don't mention AirPods. That must not reset the rest.
        options.compact = .init()
        options.compact.icons = false
        options.compact.side = 50
        for extra in ["", #","airpods":7"#] {
            defaults.set(Data(#"{"icons":false,"music":true,"wave":true,"side":50\#(extra)}"#.utf8), forKey: "panel.compact")
            precondition(PanelOptions.load(defaults) == options)
        }
        precondition(options.compact.airpods)

        // Settings from 1.4.1 have no clock. An unknown clock or position must not reset the shortcuts either.
        options.home.assign(.water, at: 0)
        options.home.showDate = false
        for extra in ["", #","clock":"sundial","photoPosition":140"#, #","clock":7,"photoPosition":"left""#] {
            defaults.set(Data(#"{"tools":["water","apps","mirror"],"twelveHour":false,"showDate":false\#(extra)}"#.utf8), forKey: "panel.home")
            precondition(PanelOptions.load(defaults) == options)
        }
        precondition(options.home.clock == .sky && options.home.photoPosition == 50)
        precondition(ClockStyle.allCases.map(\.rawValue) == ["sky", "dial", "hamster", "photo"])
        precondition(defaults.string(forKey: "kit.notes") == "keep")
        print("PASS — migration, live slider positions, panel geometry, shortcut swaps, clock choice, AirPods switch, persistence and invalid values")
    }
}
