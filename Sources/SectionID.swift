import Foundation

enum SectionID: String, CaseIterable, Codable {
    // Raw values are the stable identifiers in saved settings. The monitor took the place of the old tools page.
    case overview = "Огляд", shelf = "Файли", music = "Музика", monitor = "Сервіси", agents = "Ліміти", clipboard = "Буфер", shots = "Знімки", apps = "Програми", prefs = "Параметри"

    /// The black strip on both sides of the camera.
    static let topHeight: CGFloat = 38
    /// How long the panel takes to change its height between two pages.
    static let transitionDuration: TimeInterval = 0.4
    /// Home can be wider than the other pages. The margins are the same everywhere.
    static let contentWidth: CGFloat = 466, margin: CGFloat = 24, tall: CGFloat = 172

    var contentHeight: CGFloat {
        switch self {
        case .overview, .shelf, .music: 114
        case .monitor, .agents, .clipboard, .shots, .apps, .prefs: Self.tall
        }
    }

    static func panel(around content: CGSize) -> CGSize {
        CGSize(width: content.width + 2 * margin, height: topHeight + content.height + 13)
    }

    var title: String {
        switch self {
        case .overview: tr("Огляд", "Home")
        case .shelf: tr("Файли", "Files")
        case .music: tr("Музика", "Music")
        case .monitor: tr("Монітор", "Monitor")
        case .agents: tr("Агенти", "Agents")
        case .clipboard: tr("Буфер обміну", "Clipboard")
        case .shots: tr("Знімки", "Screenshots")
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
        case .shots: "camera.viewfinder"
        case .apps: "square.grid.2x2.fill"
        case .prefs: "gearshape.fill"
        }
    }
}

/// What the music page shows.
enum MusicView: String {
    /// The player alone, with the lyrics beside it, only the lyrics, or with the devices below it.
    case player, lyrics, words, outputs

    static let rows = 4, row: CGFloat = 36

    func height(rows: Int) -> CGFloat {
        switch self {
        case .player: SectionID.music.contentHeight
        case .lyrics, .words: SectionID.tall
        case .outputs: SectionID.music.contentHeight + 13 + CGFloat(rows) * Self.row
        }
    }
}
