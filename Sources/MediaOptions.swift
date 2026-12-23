import Foundation

/// Only dedicated music players belong in this list. Browsers have their own site rules.
/// A music-category flag alone also matches sequencers, editors and instrument plug-ins.
enum MusicPlayers {
    static let known: Set<String> = [
        "com.apple.Music", "com.apple.iTunes", "com.spotify.client", "com.tidal.desktop",
        "com.deezer.deezer-desktop", "com.amazon.music", "com.amazon.CloudPlayer",
        "com.coppertino.Vox", "com.plexamp.plexamp", "com.plexamp.plexamp-desktop",
        "com.swinsian.Swinsian", "ru.yandex.desktop-music",
        "com.qobuz.desktop", "com.brushedtype.doppler", "com.apple.classical",
        "org.cogx.cog", "com.foobar2000.mac",
        "com.github.th-ch.youtube-music", "com.apple.MusicClassical"
    ]
    // Store and direct-download editions sometimes use different identifiers.
    private static let names: Set<String> = [
        "spotify", "deezer", "tidal", "qobuz", "amazon music", "apple music", "apple music classical",
        "yandex music", "яндекс музыка", "яндекс.музыка", "яндексмузыка", "youtube music", "ytmdesktop",
        "youtube music desktop app", "yt music", "pear desktop", "cider", "soundcloud", "vk music", "vk музыка",
        "plexamp", "marvis", "swinsian", "doppler", "vox", "vox player", "cog", "foobar2000",
        "roon", "roon remote", "audirvana", "audirvāna studio", "audirvāna origin", "jriver media center",
        "strawberry", "clementine", "musikcube", "musique", "audacious", "pine player", "colibri",
        "amperfy", "feishin", "supersonic", "finamp", "elisa", "nora"
    ]

    static func contains(_ id: String, name: String?, path: String?) -> Bool {
        if known.contains(id) { return true }
        let filename = path.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
        return [name, filename].compactMap { $0 }.contains { names.contains($0.lowercased()) }
    }
}

/// Display choices only. Never pause an app just because it was excluded.
struct MediaOptions: Codable, Equatable {
    enum Wave: String, Codable, CaseIterable { case aurora, ribbon, dots }
    enum Site { case video, music, other, unknown }

    var youtube = true
    var youtubeMusic = true
    var otherSites = true
    var allApps = true
    var exceptions = Set<String>()
    /// Apps that aren't on the list of players, like VLC, Podcasts or Firefox.
    var otherApps = true
    var wave = Wave.aurora

    func allows(_ bundle: String) -> Bool { allApps != exceptions.contains(bundle) }

    mutating func set(_ bundle: String, enabled: Bool) {
        if enabled == allApps { exceptions.remove(bundle) }
        else { exceptions.insert(bundle) }
    }

    mutating func selectAll(_ on: Bool) {
        allApps = on
        exceptions.removeAll()
    }

    var filtersSites: Bool { !youtube || !youtubeMusic || !otherSites }
    var hasSite: Bool { youtube || youtubeMusic || otherSites }

    func allows(site: Site) -> Bool {
        switch site {
        case .video: youtube
        case .music: youtubeMusic
        case .other: otherSites
        // While the source is unknown, never let an excluded tab appear as generic browser audio.
        case .unknown: !filtersSites
        }
    }

    func sameSources(as other: Self) -> Bool {
        youtube == other.youtube && youtubeMusic == other.youtubeMusic && otherSites == other.otherSites
            && allApps == other.allApps && exceptions == other.exceptions && otherApps == other.otherApps
    }
}

extension MediaOptions {
    // A wave or a switch that only another version knows must not bring excluded players back.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let saved = try? values.decode(Bool.self, forKey: .youtube) { youtube = saved }
        if let saved = try? values.decode(Bool.self, forKey: .youtubeMusic) { youtubeMusic = saved }
        if let saved = try? values.decode(Bool.self, forKey: .otherSites) { otherSites = saved }
        if let saved = try? values.decode(Bool.self, forKey: .allApps) { allApps = saved }
        if let saved = try? values.decode(Set<String>.self, forKey: .exceptions) { exceptions = saved }
        if let saved = try? values.decode(Bool.self, forKey: .otherApps) { otherApps = saved }
        if let saved = try? values.decode(Wave.self, forKey: .wave) { wave = saved }
    }
}
