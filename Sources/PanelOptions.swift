import Foundation

enum KitTool: String, CaseIterable, Codable {
    case notes, apps, clip, web, counter, dates, mirror, speed, water, until
}

enum ClockStyle: String, CaseIterable, Codable {
    case sky, dial, hamster, photo

    // The dial has hands instead of digits, and the hamster leaves no room for a date.
    var hasDigits: Bool { self != .dial }
    var hasDate: Bool { self != .hamster }
}

// Keep each section independent so a reset never touches files, notes or login items.
struct PanelOptions: Equatable {
    struct Appearance: Codable, Equatable {
        static let sizes = 85.0 ... 130.0
        static let radii = 12.0 ... 42.0
        static let opacities = 80.0 ... 100.0
        var percent = 100.0
        var corner = 29.0
        var opacity = 100.0
        var scale: CGFloat { percent / 100 }

        func size(for page: SectionID) -> CGSize {
            let base = page.panelSize
            return CGSize(width: (base.width * scale).rounded(), height: (base.height * scale).rounded())
        }

        var valid: Bool {
            Self.sizes.contains(percent) && Self.radii.contains(corner) && Self.opacities.contains(opacity)
        }
    }

    struct Behavior: Codable, Equatable {
        static let opening = 0.0 ... 600.0
        static let closing = 150.0 ... 1500.0
        var hover = true
        var openMS = 160.0
        var closeMS = 420.0
        var animations = true
        var startPage: SectionID? = nil

        var valid: Bool { Self.opening.contains(openMS) && Self.closing.contains(closeMS) }
    }

    struct Compact: Codable, Equatable {
        static let widths = 36.0 ... 64.0
        var icons = true
        var music = true
        var wave = true
        var side = 39.0
        var airpods = true

        func width(camera: CGFloat, playing: Bool, listening: Bool) -> CGFloat {
            let visible = icons || camera == 0 || (music && playing) || (airpods && listening)
            return camera + (visible ? 2 * side : 0) + 20
        }
    }

    struct Home: Codable, Equatable {
        static let positions = 0.0 ... 100.0
        private(set) var tools: [KitTool] = [.notes, .apps, .mirror]
        var twelveHour = false
        var showDate = true
        var clock = ClockStyle.sky
        // Which part of a photo that is not square stays in the round clock.
        var photoPosition = 50.0

        mutating func assign(_ tool: KitTool, at index: Int) {
            guard tools.indices.contains(index) else { return }
            if let other = tools.firstIndex(of: tool) {
                tools.swapAt(other, index)
            } else { tools[index] = tool }
        }
    }

    var appearance = Appearance()
    var behavior = Behavior()
    var compact = Compact()
    var home = Home()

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
        if let value: Home = read("panel.home"), value.tools.count == 3, Set(value.tools).count == 3 {
            result.home = value
        }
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
    }
}

extension PanelOptions.Home {
    // Settings saved before 1.4.2 have no clock. A missing or unknown one must not reset the shortcuts.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        tools = try values.decode([KitTool].self, forKey: .tools)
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
