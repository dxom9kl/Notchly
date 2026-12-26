import AppKit
import Combine
import UniformTypeIdentifiers

/// Destinations are independent of the current load of files in the bubble.
@MainActor
final class BubbleRoutes: ObservableObject {
    @Published private(set) var folders: [URL]
    @Published private(set) var apps: [URL]

    /// File-type suggestions omit messengers even when they accept file drops.
    /// Keep these independent of the current selection and its suggestion limit.
    @Published private(set) var telegram: [URL] = []
    private var detected: [URL] = []
    @Published private(set) var otherMessengers: [URL] = []
    var messengers: [URL] { telegram + otherMessengers.filter { !telegram.contains($0) } }
    private var extraClients: [URL]
    private static let extraKey = "panel.bubble.extraTelegramClients"
    private let defaults: UserDefaults
    private static let folderKey = "panel.bubble.favoriteFolders"
    private static let appKey = "panel.bubble.favoriteApps"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        extraClients = Self.restore(defaults, key: Self.extraKey, application: true)
        telegram = extraClients
        folders = Self.restore(defaults, key: Self.folderKey, application: false)
        apps = Self.restore(defaults, key: Self.appKey, application: true)
    }

    func pinFolder(_ url: URL) {
        guard let folder = Self.destination(url, application: false), !folders.contains(folder) else { return }
        folders.append(folder)
        save(folders, key: Self.folderKey)
    }

    func removeFolder(_ url: URL) {
        let path = url.resolvingSymlinksInPath().path
        folders.removeAll { $0.path == path }
        save(folders, key: Self.folderKey)
    }

    func pinApp(_ url: URL) {
        guard let app = Self.destination(url, application: true), !apps.contains(app) else { return }
        apps.append(app)
        save(apps, key: Self.appKey)
    }

    func removeApp(_ url: URL) {
        let path = url.resolvingSymlinksInPath().path
        apps.removeAll { $0.path == path }
        save(apps, key: Self.appKey)
    }

    private func save(_ urls: [URL], key: String) {
        defaults.set(urls.map { url in
            var entry: [String: Any] = ["path": url.path]
            entry["bookmark"] = try? url.bookmarkData()
            return entry
        }, forKey: key)
    }

    private static func restore(_ defaults: UserDefaults, key: String, application: Bool) -> [URL] {
        var seen = Set<URL>()
        let entries = defaults.array(forKey: key) as? [[String: Any]] ?? []
        return entries.compactMap { entry in
            guard let path = entry["path"] as? String, path.hasPrefix("/") else { return nil }
            var url = URL(fileURLWithPath: path, isDirectory: true)
            // Bookmarks follow moves. Never reconnect a share or prompt at startup.
            if let bookmark = entry["bookmark"] as? Data {
                var stale = false
                guard let resolved = try? URL(resolvingBookmarkData: bookmark,
                                              options: [.withoutUI, .withoutMounting],
                                              bookmarkDataIsStale: &stale) else { return nil }
                url = resolved
            }
            guard let item = destination(url, application: application), seen.insert(item).inserted else { return nil }
            return item
        }
    }

    private nonisolated static func local(_ url: URL) -> Bool {
        url.isFileURL && (url.host ?? "").isEmpty && url.path.hasPrefix("/")
    }

    private nonisolated static func destination(_ url: URL, application: Bool) -> URL? {
        guard local(url) else { return nil }
        let item = url.resolvingSymlinksInPath()
        guard let values = try? item.resourceValues(forKeys: [.volumeIsLocalKey, .isDirectoryKey, .isApplicationKey]),
              values.volumeIsLocal == true, values.isDirectory == true,
              (values.isApplication == true) == application else { return nil }
        if application {
            guard item.pathExtension.lowercased() == "app", item.path != Bundle.main.bundleURL.path,
                  let executable = Bundle(url: item)?.executableURL,
                  FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        }
        return URL(fileURLWithPath: item.path, isDirectory: true)
    }

    /// Resolve the scheme locally. Neither opening the URL nor launching a
    /// client is necessary. Query only on presentation, never on pointer moves.
    func refreshMessengers() async {
        async let lookup = Self.installedOtherMessengers()
        let clients = await Self.installedTelegramClients()
        let others = await lookup
        guard !Task.isCancelled else { return }
        detected = clients
        updateTelegram()
        if otherMessengers != others { otherMessengers = others }
    }

    // These clients don't necessarily support files via Open With. Resolve
    // only installed apps, then decide the handoff for the whole selection.
    private nonisolated static let chatIDs = [
        "net.whatsapp.WhatsApp", "com.hnc.Discord", "com.apple.MobileSMS", "com.apple.iChat",
        "org.whispersystems.signal-desktop", "com.tinyspeck.slackmacgap", "com.viber.osx",
        "com.microsoft.teams2", "com.tencent.xinWeChat", "com.hnc.DiscordCanary", "com.hnc.DiscordPTB"
    ]

    nonisolated static func installedOtherMessengers() async -> [URL] {
        var seen = Set<String>()
        return chatIDs.compactMap { id in
            guard !Task.isCancelled, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id),
                  let app = destination(url, application: true), seen.insert(key(app)).inserted else { return nil }
            return app
        }
    }

    enum Handoff { case direct, compose, manual }

    nonisolated static func handoff(for app: URL, files: [URL]) -> Handoff {
        guard let bundle = Bundle(url: app), let id = bundle.bundleIdentifier else { return .direct }
        if id == "com.apple.MobileSMS" || id == "com.apple.iChat" { return .compose }
        guard chatIDs.contains(id) else { return .direct }
        // Only pass the original URLs to WhatsApp when it declares support
        // for every item. Discord has no document handler on macOS.
        guard id == "net.whatsapp.WhatsApp", files.count <= 256,
              let types = bundle.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]] else { return .manual }
        let accepted = types.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] }.compactMap { UTType($0) }
        let supported = files.allSatisfy { url in
            guard !url.hasDirectoryPath, let type = UTType(filenameExtension: url.pathExtension) else { return false }
            return accepted.contains { type.conforms(to: $0) }
        }
        return supported ? .direct : .manual
    }

    nonisolated static func installedTelegramClients() async -> [URL] {
        let workspace = NSWorkspace.shared
        let handlers = workspace.urlsForApplications(toOpen: URL(string: "tg://")!)
        let known = ["ru.keepcoder.Telegram", "org.telegram.desktop", "one.ayugram.AyuGramDesktop"]
            .flatMap { workspace.urlsForApplications(withBundleIdentifier: $0) }
        return telegramClients(known + handlers)
    }

    // Some forks keep the upstream bundle identifier but ship a different
    // executable. Keep those distinct, even if Launch Services groups them.
    private nonisolated static func key(_ url: URL) -> String {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, !id.isEmpty else { return url.path }
        return id.lowercased() + "/" + (bundle.executableURL?.lastPathComponent ?? "")
    }

    nonisolated static func telegramClients(_ candidates: [URL]) -> [URL] {
        var seen = Set<String>()
        var paths = Set<String>()
        // Prefer the installed copy over a duplicate on a mounted installer.
        let local = FileManager.default.urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask])
        func installed(_ url: URL) -> Bool { local.contains { url.path.hasPrefix($0.path + "/") } }
        let ordered = candidates.filter(installed) + candidates.filter { !installed($0) }
        let apps = ordered.compactMap { url -> (url: URL, rank: Int)? in
            guard !Task.isCancelled, let app = destination(url, application: true),
                  paths.insert(app.path).inserted else { return nil }
            let id = Bundle(url: app)?.bundleIdentifier?.lowercased() ?? ""
            guard seen.insert(key(app)).inserted else { return nil }
            let name = app.deletingPathExtension().lastPathComponent.lowercased()
            let rank: Int
            if id == "ru.keepcoder.telegram" || id == "org.telegram.desktop" || name == "telegram" { rank = 0 }
            else if id == "one.ayugram.ayugramdesktop" || name == "ayugram" { rank = 1 }
            else { rank = 2 }
            return (app, rank)
        }
        return apps.sorted { a, b in
            a.rank == b.rank ? a.url.lastPathComponent.localizedStandardCompare(b.url.lastPathComponent) == .orderedAscending : a.rank < b.rank
        }.map(\.url)
    }

    /// Some builds don't register tg://. The user can explicitly add those.
    @discardableResult func addTelegram(_ url: URL) -> Bool {
        guard let app = Self.destination(url, application: true) else { return false }
        if !messengers.contains(where: { Self.key($0) == Self.key(app) }) {
            extraClients.append(app)
            save(extraClients, key: Self.extraKey)
            updateTelegram()
        }
        return true
    }

    func isExtra(_ url: URL) -> Bool { extraClients.contains(url) && !detected.contains(url) }

    func removeTelegram(_ url: URL) {
        extraClients.removeAll { $0 == url }
        save(extraClients, key: Self.extraKey)
        updateTelegram()
    }

    private func updateTelegram() {
        let current = extraClients.isEmpty ? detected : Self.telegramClients(detected + extraClients)
        if telegram != current { telegram = current }
    }

    /// Exclude the quick row, including copies registered at a second URL.
    func ordinaryApps(_ candidates: [URL]) -> [URL] {
        guard !messengers.isEmpty else { return candidates }
        let ids = Set(messengers.map(Self.key))
        return candidates.filter { !ids.contains(Self.key($0)) }
    }

    func suggestions(for files: [URL]) async -> [URL] {
        let matches = await Self.commonApps(for: files) { NSWorkspace.shared.urlsForApplications(toOpen: $0) }
        let pinned = Set(apps)
        return Array(matches.lazy.filter { !pinned.contains($0) }.prefix(12))
    }

    /// Ask Launch Services once per type, off the main actor. On very large loads
    /// leave the choice to the user instead of guessing from a partial sample.
    nonisolated static func commonApps(for files: [URL], lookup: (UTType) -> [URL]) async -> [URL] {
        guard !files.isEmpty, files.count <= 256 else { return [] }
        var types = Set<UTType>()
        var matches: [URL] = []
        for file in files {
            guard !Task.isCancelled, local(file),
                  let type = try? file.resourceValues(forKeys: [.contentTypeKey]).contentType else { return [] }
            guard types.insert(type).inserted else { continue }
            guard types.count <= 16 else { return [] }
            let candidates = lookup(type)
            if types.count == 1 {
                matches = candidates
            } else {
                let paths = Set(candidates.map(\.path))
                matches.removeAll { !paths.contains($0.path) }
            }
            if matches.isEmpty { return [] }
        }
        var seen = Set<URL>()
        return matches.compactMap { url in
            guard !Task.isCancelled, let app = destination(url, application: true),
                  seen.insert(app).inserted else { return nil }
            return app
        }
    }

    func open(_ files: [URL], in application: URL) async throws {
        let app = try await Self.validate(files, in: application)
        try Task.checkCancellation()
        _ = try await NSWorkspace.shared.open(files, withApplicationAt: app, configuration: .init())
    }

    nonisolated static func validate(_ files: [URL], in application: URL) async throws -> URL {
        guard !files.isEmpty, let app = destination(application, application: true) else {
            throw CocoaError(.fileNoSuchFile)
        }
        for file in files {
            try Task.checkCancellation()
            guard local(file), FileManager.default.fileExists(atPath: file.path) else {
                throw CocoaError(.fileNoSuchFile)
            }
        }
        return app
    }
}
