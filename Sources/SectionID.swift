import Foundation

enum SectionID: String, CaseIterable, Codable {
    // Raw values are the stable identifiers in saved settings. The monitor took the place of the old tools page.
    case overview = "Огляд", shelf = "Файли", music = "Музика", monitor = "Сервіси", clipboard = "Буфер", apps = "Програми", prefs = "Параметри"

    static let headerHeight: CGFloat = 38
    static let transitionDuration: TimeInterval = 0.2

    var contentHeight: CGFloat {
        switch self {
        case .overview, .shelf, .music: 114
        case .monitor, .clipboard, .apps, .prefs: 172
        }
    }

    var panelSize: CGSize {
        CGSize(width: 514, height: Self.headerHeight + contentHeight + 13)
    }

    var title: String {
        switch self {
        case .overview: tr("Огляд", "Home")
        case .shelf: tr("Файли", "Files")
        case .music: tr("Музика", "Music")
        case .monitor: tr("Монітор", "Monitor")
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
        case .clipboard: "list.clipboard.fill"
        case .apps: "square.grid.2x2.fill"
        case .prefs: "gearshape.fill"
        }
    }
}
