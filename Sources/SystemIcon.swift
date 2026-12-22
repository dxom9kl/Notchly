import AppKit
import UniformTypeIdentifiers

/// What a click on a hidden menu bar icon opens.
enum IconTarget: Equatable {
    /// An app, by its path.
    case app(String)
    /// A page of System Settings, by its identifier.
    case settings(String)
    /// Notchly's own player.
    case music
    /// The search field of Spotlight, which appears in the middle of the screen.
    case search
    /// Only the icon's own menu.
    case menu

    /// The app of an icon. Helpers that own an icon often live inside the app that the user knows.
    init(owner path: String) {
        var app = ""
        for part in (path as NSString).pathComponents {
            app = (app as NSString).appendingPathComponent(part)
            if part.lowercased().hasSuffix(".app") { break }
        }
        self = .app(app)
    }
}

/// The menu bar items of macOS itself. A few of its processes own them all and have no icon worth showing,
/// so each item gets the one from System Settings.
enum SystemIcon: CaseIterable {
    case wifi, bluetooth, sound, battery, focus, airdrop, mirroring, stageManager, keyboardLight, display, nowPlaying
    case siri, inputSource, spotlight, timeMachine, vpn, weather, hearing, accessibility, users, other

    /// Nil for the items of other apps.
    init?(owner: String?, identifier: String?, label: String?) {
        guard let owner, owner.hasPrefix("com.apple.") else { return nil }
        switch owner {
        case "com.apple.TextInputMenuAgent": self = .inputSource
        case "com.apple.Spotlight": self = .spotlight
        case "com.apple.Siri": self = .siri
        case "com.apple.controlcenter", "com.apple.systemuiserver":
            // Some items have an identifier like com.apple.menuextra.wifi, the others only a name.
            let text = [identifier, label].compactMap { $0 }.joined(separator: " ").lowercased().filter { $0.isLetter || $0 == "." }
            self = Self.allCases.first { kind in kind.words.contains { text.contains($0) } } ?? .other
        default:
            guard owner.lowercased().contains("weather") else { return nil }
            self = .weather
        }
    }

    private var words: [String] {
        switch self {
        case .wifi: ["wifi", "airport"]
        case .bluetooth: ["bluetooth"]
        case .sound: ["menuextra.sound", "menuextra.volume"]
        case .battery: ["battery"]
        case .focus: ["focus", "donotdisturb"]
        case .airdrop: ["airdrop"]
        case .mirroring: ["mirroring", "airplay"]
        case .stageManager: ["stagemanager"]
        case .keyboardLight: ["keyboardbrightness"]
        case .display: ["display"]
        case .nowPlaying: ["nowplaying"]
        case .siri: ["siri"]
        case .inputSource: ["textinput"]
        case .spotlight: ["spotlight"]
        case .timeMachine: ["timemachine"]
        case .vpn: ["vpn"]
        case .weather: ["weather"]
        case .hearing: ["hearing"]
        case .accessibility: ["accessibility"]
        case .users: ["user"]
        case .other: []
        }
    }

    /// These items have no app of their own, so most of them open their page in System Settings.
    var target: IconTarget {
        switch self {
        case .wifi: .settings("com.apple.wifi-settings-extension")
        case .bluetooth: .settings("com.apple.BluetoothSettings")
        case .sound: .settings("com.apple.Sound-Settings.extension")
        case .battery: .settings("com.apple.Battery-Settings.extension")
        case .focus: .settings("com.apple.Focus-Settings.extension")
        case .airdrop: .settings("com.apple.AirDrop-Handoff-Settings.extension")
        case .mirroring, .display: .settings("com.apple.Displays-Settings.extension")
        case .stageManager: .settings("com.apple.Desktop-Settings.extension")
        case .keyboardLight, .inputSource: .settings("com.apple.Keyboard-Settings.extension")
        case .nowPlaying: .music
        case .siri: .app("/System/Applications/Siri.app")
        case .spotlight: .search
        case .timeMachine: .settings("com.apple.Time-Machine-Settings.extension")
        case .vpn: .settings("com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension")
        case .weather: .app("/System/Applications/Weather.app")
        case .hearing, .accessibility: .settings("com.apple.Accessibility-Settings.extension")
        case .users: .settings("com.apple.Users-Groups-Settings.extension")
        case .other: .settings("com.apple.ControlCenter-Settings.extension")
        }
    }

    /// The icon of the same thing in System Settings, or the app that the item belongs to.
    private var source: String? {
        switch self {
        case .wifi: "wifi"
        case .bluetooth: "bluetooth"
        case .sound: "sound"
        case .battery: "battery"
        case .focus: "focus"
        case .airdrop: "airdrop"
        case .mirroring: "airplay-video"
        case .stageManager: "stage-manager"
        case .keyboardLight: "keyboard-brightness"
        case .display: "display"
        case .nowPlaying: nil
        case .siri: "/System/Applications/Siri.app"
        case .inputSource: "keyboard"
        case .spotlight: "search"
        case .timeMachine: "/System/Applications/Time Machine.app"
        case .vpn: "vpn"
        case .weather: "/System/Applications/Weather.app"
        case .hearing: "hearing"
        case .accessibility: "accessibility"
        case .users: "users.group"
        case .other: "control-center"
        }
    }

    private var drawing: (symbol: String, color: NSColor) {
        switch self {
        case .wifi: ("wifi", .systemBlue)
        case .bluetooth: ("wave.3.right", .systemBlue)
        case .sound: ("speaker.wave.2.fill", .systemPink)
        case .battery: ("battery.75percent", .systemGreen)
        case .focus: ("moon.fill", .systemIndigo)
        case .airdrop: ("dot.radiowaves.left.and.right", .systemBlue)
        case .mirroring: ("airplayvideo", .systemBlue)
        case .stageManager: ("squares.leading.rectangle", .systemBlue)
        case .keyboardLight: ("light.max", .systemBlue)
        case .display: ("sun.max.fill", .systemBlue)
        case .nowPlaying: ("play.fill", .systemOrange)
        case .siri: ("waveform", .systemPurple)
        case .inputSource: ("keyboard.fill", .systemGray)
        case .spotlight: ("magnifyingglass", .systemGray)
        case .timeMachine: ("clock.arrow.circlepath", .systemTeal)
        case .vpn: ("network", .systemBlue)
        case .weather: ("cloud.sun.fill", .systemBlue)
        case .hearing: ("ear", .systemBlue)
        case .accessibility: ("accessibility", .systemBlue)
        case .users: ("person.2.fill", .systemBlue)
        case .other: ("switch.2", .systemGray)
        }
    }

    /// Asks a service of macOS that can be slow, so this belongs in the background.
    func image() -> NSImage {
        if let source, source.hasPrefix("/") {
            if FileManager.default.fileExists(atPath: source) { return AppCatalog.picture(source) }
        } else if let source, let type = UTType("com.apple.graphic-icon.\(source)") {
            return AppCatalog.drawn(NSWorkspace.shared.icon(for: type))
        }
        return tile()
    }

    /// The same look for a macOS that has no such icon.
    func tile() -> NSImage {
        let (symbol, color) = drawing
        return NSImage(size: NSSize(width: 48, height: 48), flipped: false) { area in
            let box = area.insetBy(dx: 4, dy: 4)
            let shape = NSBezierPath(roundedRect: box, xRadius: box.width * 0.24, yRadius: box.width * 0.24)
            NSGradient(starting: color.blended(withFraction: 0.28, of: .white) ?? color, ending: color)?.draw(in: shape, angle: -90)
            let look = NSImage.SymbolConfiguration(pointSize: box.width * 0.5, weight: .medium).applying(.init(paletteColors: [.white]))
            guard let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return true }
            let scale = min(1, box.width * 0.72 / glyph.size.width, box.width * 0.62 / glyph.size.height)
            let size = NSSize(width: glyph.size.width * scale, height: glyph.size.height * scale)
            glyph.draw(in: NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height))
            return true
        }
    }
}
