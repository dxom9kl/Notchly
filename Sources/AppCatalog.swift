import AppKit

/// The installed apps, for the Apps page, the shortcuts on Home and the settings.
@MainActor
final class AppCatalog: ObservableObject {
    /// The path identifies an app.
    struct Entry: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var scanned = false
    /// The next click on an app puts it on Home.
    @Published var choosing = false
    /// The icons that are ready, by path.
    @Published private(set) var icons: [String: NSImage] = [:]
    private var refreshing = false
    private let picture: @Sendable (_ path: String) -> NSImage

    init(picture: @escaping @Sendable (_ path: String) -> NSImage = { AppCatalog.picture($0) }) { self.picture = picture }

    private var preparing = Set<String>()
    /// Opening the notch should only load Home shortcuts. The app picker,
    /// media settings and full Apps page request the complete catalog.
    func prepareHome(_ paths: [String]) {
        let pending = paths.filter { icons[$0] == nil && preparing.insert($0).inserted }
        guard !pending.isEmpty else { return }
        let draw = picture
        Task {
            let ready = await Task.detached(priority:.userInitiated) {
                pending.filter(FileManager.default.fileExists).map { ($0, draw($0)) }
            }.value
            preparing.subtract(pending)
            if !ready.isEmpty { icons.merge(ready) { current,_ in current } }
        }
    }

    /// Gets the icons of the apps on Home ready, wherever these apps are.
    func prepare(_ paths: [String]) {
        if !scanned || paths.contains(where: { icons[$0] == nil && FileManager.default.fileExists(atPath: $0) }) { refresh(first: paths) }
    }

    /// Looks for the installed apps, then draws their icons, beginning with the ones in `first`.
    func refresh(first: [String] = []) {
        guard !refreshing else { return }
        refreshing = true
        let picture = picture
        Task {
            let found = await Task.detached(priority: .userInitiated) { Self.scan() }.value
            if found != entries { entries = found }
            // The list doesn't wait for the icons. They come from a service of macOS, which can be slow to answer.
            scanned = true
            let preferred = Set(first)
            let available = await Task.detached(priority:.userInitiated) {
                first.filter(FileManager.default.fileExists)
            }.value
            let candidates = available + found.map(\.id).filter { !preferred.contains($0) }
            let missing = candidates.filter { icons[$0] == nil && !preparing.contains($0) }
            var offset = 0
            while offset < missing.count {
                // Deliver the first visible icons quickly, then amortize the
                // cost of notifying every catalog observer on long lists.
                let batch = offset < 28 ? 7 : 32
                let next = missing[offset...].prefix(batch)
                let drawn = await Task.detached(priority: offset < 28 ? .userInitiated : .utility) {
                    next.map { ($0, picture($0)) }
                }.value
                if !drawn.isEmpty { icons.merge(drawn) { current,_ in current } }
                offset += next.count
            }
            refreshing = false
        }
    }

    /// Re-read the mounted app when the user changes its image in Finder.
    func reloadArtwork(_ paths:[String]) async {
        let read = picture
        let changed = await Task.detached(priority:.utility) {
            paths.prefix(256).map { ($0,read($0)) }
        }.value
        guard !Task.isCancelled else { return }
        icons.merge(changed) { _,new in new }
    }

    /// Draws an icon once in the background. A page full of icon files would open with a hitch.
    nonisolated static func picture(_ path: String, side: Int = 96) -> NSImage {
        // Safari is a link into the system. The icon of a link itself has an arrow.
        drawn(NSWorkspace.shared.icon(forFile: URL(fileURLWithPath: path).resolvingSymlinksInPath().path), side: side)
    }

    nonisolated static func drawn(_ icon: NSImage, side: Int = 96) -> NSImage {
        guard let space = CGColorSpace(name: CGColorSpace.displayP3),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return icon }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.current?.imageInterpolation = .high
        icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage().map { NSImage(cgImage: $0, size: NSSize(width: side / 2, height: side / 2)) } ?? icon
    }

    nonisolated static func name(_ path: String) -> String {
        let name = FileManager.default.displayName(atPath: path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    static func open(_ path: String, failed: @escaping () -> Void = {}) {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init()) { app, _ in
            DispatchQueue.main.async {
                if app != nil { NotificationCenter.default.post(name: .init("NotchlyClose"), object: nil) } else { failed() }
            }
        }
    }

    private nonisolated static func scan() -> [Entry] {
        let files = FileManager.default
        // These two are not among the visible files. Safari is a hidden link.
        var paths = Set(["/System/Library/CoreServices/Finder.app", "/Applications/Safari.app"].filter(files.fileExists))
        func visit(_ folder: URL, deeper: Bool) {
            let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
            guard let children = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: .skipsHiddenFiles) else { return }
            for url in children {
                if url.pathExtension.lowercased() == "app" { paths.insert(url.path) }
                else if deeper, let values = try? url.resourceValues(forKeys: Set(keys)), values.isDirectory == true, values.isPackage != true {
                    visit(url, deeper: false)
                }
            }
        }
        for folder in [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/System/Applications"),
                       files.homeDirectoryForCurrentUser.appendingPathComponent("Applications")] { visit(folder, deeper: true) }
        return paths.map { Entry(id: $0, name: name($0)) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Finds apps by the shown name or by the name of the file, which is often English.
    nonisolated static func search(_ entries: [Entry], _ text: String, first: [String]) -> [Entry] {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let found = words.isEmpty ? entries : entries.filter {
            $0.name.localizedCaseInsensitiveContains(words) || ($0.id as NSString).lastPathComponent.localizedCaseInsensitiveContains(words)
        }
        guard words.isEmpty else {
            // What starts with the typed letters is the likeliest choice.
            return found.filter { $0.name.lowercased().hasPrefix(words.lowercased()) } + found.filter { !$0.name.lowercased().hasPrefix(words.lowercased()) }
        }
        return first.compactMap { path in found.first { $0.id == path } } + found.filter { !first.contains($0.id) }
    }
}
