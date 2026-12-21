import Foundation

enum SectionID: String, CaseIterable, Codable {
    case overview = "Огляд", shelf = "Файли", music = "Музика", tools = "Сервіси", prefs = "Параметри"

    static let headerHeight: CGFloat = 38
    static let transitionDuration: TimeInterval = 0.2

    var contentHeight: CGFloat {
        switch self {
        case .overview, .shelf, .music: 114
        case .tools, .prefs: 172
        }
    }

    var panelSize: CGSize {
        CGSize(width: 514, height: Self.headerHeight + contentHeight + 13)
    }

    // Raw values are the stable identifiers in existing lastTab preferences.
    var title: String {
        switch self {
        case .overview: tr("Огляд", "Home")
        case .shelf: tr("Файли", "Files")
        case .music: tr("Музика", "Music")
        case .tools: tr("Інструменти", "Tools")
        case .prefs: tr("Параметри", "Settings")
        }
    }
    var glyph: String {
        switch self {
        case .overview: "house.fill"
        case .shelf: "tray.full.fill"
        case .music: "music.note"
        case .tools: "square.grid.2x2.fill"
        case .prefs: "gearshape.fill"
        }
    }
}
