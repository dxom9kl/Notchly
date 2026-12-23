import Foundation

/// Display choices only. Never pause an app just because it was excluded.
struct MediaOptions: Codable, Equatable {
    enum Wave: String, Codable, CaseIterable { case aurora, ribbon, dots }
    enum Site { case video, music, other, unknown }

    var youtube = true
    var youtubeMusic = true
    var otherSites = true
    var allApps = true
    var exceptions = Set<String>()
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
            && allApps == other.allApps && exceptions == other.exceptions
    }
}
