import Foundation

enum SectionID: String, CaseIterable, Codable {
    // Raw values are the stable identifiers in saved settings. The monitor took the place of the old tools page.
    case overview = "Огляд", shelf = "Файли", music = "Музика", monitor = "Сервіси", agents = "Ліміти", clipboard = "Буфер", apps = "Програми", prefs = "Параметри"

    static let headerHeight: CGFloat = 38
    /// How long the panel takes to change its height between two pages.
    static let transitionDuration: TimeInterval = 0.4
    static let width: CGFloat = 514, tall: CGFloat = 172

    var contentHeight: CGFloat {
        switch self {
        case .overview, .shelf, .music: 114
        case .monitor, .agents, .clipboard, .apps, .prefs: Self.tall
        }
    }

    static func height(around content: CGFloat) -> CGFloat { headerHeight + content + 13 }

    var panelSize: CGSize {
        CGSize(width: Self.width, height: Self.height(around: contentHeight))
    }

    var title: String {
        switch self {
        case .overview: tr("Огляд", "Home")
        case .shelf: tr("Файли", "Files")
        case .music: tr("Музика", "Music")
        case .monitor: tr("Монітор", "Monitor")
        case .agents: tr("Ліміти ШІ", "AI limits")
        case .clipboard: tr("Буфер обміну", "Clipboard")
        case .apps: tr("Програми", "Apps")
        case .prefs: tr("Параметри", "Settings")
        }
    }
    var glyph: String {
        switch self {
        case .overview: "house.fill"
        case .shelf: "tray.full.fill"
        case .music: "music.note"
        case .monitor: "gauge.with.dots.needle.50percent"
        case .agents: "sparkles"
        case .clipboard: "list.clipboard.fill"
        case .apps: "square.grid.2x2.fill"
        case .prefs: "gearshape.fill"
        }
    }
}
