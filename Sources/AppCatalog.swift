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

    /// Looks for the installed apps, then draws their icons, beginning with the ones in `first`.
    func refresh(first: [String] = []) {
        guard !refreshing else { return }
        refreshing = true
        Task {
            let found = await Task.detached(priority: .userInitiated) { Self.scan() }.value
            if found != entries { entries = found }
            // The list doesn't wait for the icons. A slow Mac can need a second for each one that it has never drawn.
            scanned = true
            var missing = Self.search(found, "", first: first).map(\.id).filter { icons[$0] == nil }
            while !missing.isEmpty {
                let next = Array(missing.prefix(7))
                missing.removeFirst(next.count)
                let drawn = await Task.detached(priority: .userInitiated) { next.map { ($0, Self.picture($0)) } }.value
                icons.merge(drawn) { _, new in new }
            }
            refreshing = false
        }
    }

    /// For the few apps on Home, which don't wait.
    func icon(_ path: String) -> NSImage { icons[path] ?? Self.fileIcon(path) }

    /// Safari is a link into the system. The icon of a link itself has an arrow.
    private nonisolated static func fileIcon(_ path: String) -> NSImage {
        NSWorkspace.shared.icon(forFile: URL(fileURLWithPath: path).resolvingSymlinksInPath().path)
    }

    /// Draws an icon once in the background. A page full of icon files would open with a hitch.
    private nonisolated static func picture(_ path: String) -> NSImage {
        let icon = fileIcon(path), side = 96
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
