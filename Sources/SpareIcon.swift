import AppKit

/// Some messengers and other apps bring several icons and hand the chosen one to the Dock of macOS while they run. Nobody can ask for it there.
/// But the icons lie in the app, and its settings say which one it is. Both can be read without running anything of the app,
/// and of the settings only what they say about an icon is looked at.
enum SpareIcon {
    enum Source: Equatable, Sendable {
        /// The name of a picture that the app brings.
        case own(String)
        /// A picture that somebody has given to the app.
        case file(String)
    }
    /// What an app brings and where its settings can be.
    struct Shelf: Sendable {
        /// By the words that settings use for them.
        let icons: [String: String]
        let usual: Set<String>
        /// The app itself says that these are its icons. Otherwise only the names of its files do.
        let declared: Bool
        let id: String, names: [String]
    }

    /// Letters and digits only: settings and files write the same name in different ways.
    static func plain(_ text: String) -> String { String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }) }

    /// `AppIcon-Night2` is also `night2`.
    static func words(for name: String) -> [String] {
        let letters = Array(name)
        var starts = [0]
        for i in letters.indices.dropFirst() where (!letters[i-1].isLetter && !letters[i-1].isNumber) || (letters[i-1].isLowercase && letters[i].isUppercase) { starts.append(i) }
        var words: [String] = []
        for start in starts { let word = plain(String(letters[start...])); if word.count > 1, !words.contains(word) { words.append(word) } }
        return words
    }

    static func shelf(of path: String) -> Shelf? {
        // Not from Bundle: that remembers an app as it was before an update.
        guard let data = FileManager.default.contents(atPath: path + "/Contents/Info.plist"),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any], let id = info["CFBundleIdentifier"] as? String,
              !id.hasPrefix("com.apple.") else { return nil }
        // macOS asks people before one app may look into the container of another. An icon isn't worth such a question.
        guard !FileManager.default.fileExists(atPath: FileManager.default.homeDirectoryForCurrentUser.path + "/Library/Containers/" + id) else { return nil }
        func base(_ name: Any?) -> String? { (name as? String).map { ($0 as NSString).pathExtension.lowercased() == "icns" ? ($0 as NSString).deletingPathExtension : $0 } }
        let usual = [base(info["CFBundleIconFile"]), base(info["CFBundleIconName"])].compactMap { $0 }
        let spare = ((info["CFBundleIcons"] as? [String: Any])?["CFBundleAlternateIcons"] as? [String: Any]).map { Array($0.keys) } ?? []
        var icons = spare
        if spare.isEmpty {
            let documents = Set((info["CFBundleDocumentTypes"] as? [[String: Any]] ?? []).compactMap { base($0["CFBundleTypeIconFile"]) })
            let other = ["menu", "tray", "status", "template", "document", "toolbar", "folder", "file", "about", "alert", "@2x", "@3x"]
            icons = ((try? FileManager.default.contentsOfDirectory(atPath: path + "/Contents/Resources")) ?? []).filter { file in
                let name = (file as NSString).deletingPathExtension, low = name.lowercased()
                return ["png", "icns"].contains((file as NSString).pathExtension.lowercased()) && (low.hasPrefix("icon") || low.contains("appicon") || low.contains("dockicon"))
                    && !documents.contains(name) && !usual.contains(name) && !other.contains(where: low.contains)
            }
        }
        guard !icons.isEmpty, icons.count < 200 else { return nil }
        // A word that fits two of them says nothing.
        var found: [String: String] = [:], doubtful = Set<String>()
        for icon in (icons + usual).sorted() {
            let name = (icon as NSString).pathExtension.isEmpty ? icon : (icon as NSString).deletingPathExtension
            for word in Set(words(for: name) + [plain(icon)]) { if let other = found[word], other != icon { doubtful.insert(word) } else { found[word] = icon } }
        }
        doubtful.forEach { found[$0] = nil }
        let names = [info["CFBundleDisplayName"], info["CFBundleName"], info["CFBundleExecutable"], id].compactMap { $0 as? String }
        return Shelf(icons: found, usual: Set(usual), declared: !spare.isEmpty, id: id, names: Array(Set(names.map { $0.lowercased() }.filter { $0.count > 2 })))
    }

    /// How surely a setting is about the icon of the app: 2 when it says so, 1 when it only speaks of an icon.
    static func weight(of key: String) -> Int {
        let key = plain(key)
        if ["appicon", "dockicon", "applicationicon", "alternateicon", "bundleicon"].contains(where: key.contains), !key.contains("icons") { return 2 }
        return key == "icon" || ["iconname", "icontheme", "iconstyle", "iconvariant", "iconpreference", "customicon", "selectedicon", "currenticon"].contains(where: key.contains) ? 1 : 0
    }

    /// The icon that the notes of an app name. Nothing, if it's the usual one or none that the app has.
    static func choice(in notes: [(key: String, value: String)], from shelf: Shelf) -> Source? {
        for weight in shelf.declared ? [2, 1] : [2] {
            for note in notes where Self.weight(of: note.key) == weight {
                if let icon = shelf.icons[plain(note.value)] { return shelf.usual.contains(icon) ? nil : .own(icon) }
                let path = note.value.hasPrefix("file://") ? URL(string: note.value)?.path ?? "" : (note.value as NSString).expandingTildeInPath
                if weight == 2, path.hasPrefix("/"), ["png", "icns", "jpg", "jpeg", "tiff", "heic", "webp"].contains((path as NSString).pathExtension.lowercased()),
                   FileManager.default.fileExists(atPath: path) { return .file(path) }
            }
        }
        return nil
    }

    /// Everything that the settings of an app say about an icon, from its preferences and from files with settings in its folder.
    static func notes(of shelf: Shelf, in support: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")) -> [(key: String, value: String)] {
        var notes: [(key: String, value: String)] = []
        if let all = CFPreferencesCopyKeyList(shelf.id as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String] {
            for key in all.sorted() where weight(of: key) > 0 {
                if let value = CFPreferencesCopyValue(key as CFString, shelf.id as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String { notes.append((key, value)) }
            }
        }
        // Files are only worth the effort when the app says that it has other icons.
        guard shelf.declared else { return notes }
        let files = FileManager.default, keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        func children(_ folder: URL) -> [URL] { (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles))?.sorted { $0.path < $1.path } ?? [] }
        func belongs(_ folder: String) -> Bool {
            shelf.names.contains { name in
                let folder = folder.lowercased()
                return folder == name || folder.hasPrefix(name) && !(folder.dropFirst(name.count).first.map { $0.isLetter || $0.isNumber } ?? false)
            }
        }
        for folder in children(support) where belongs(folder.lastPathComponent) {
            var inside = children(folder)
            for deeper in inside.prefix(60) where (try? deeper.resourceValues(forKeys: keys).isDirectory) == true { inside += children(deeper) }
            for file in inside.prefix(600) where ["json", "plist"].contains(file.pathExtension.lowercased()) {
                let name = file.lastPathComponent.lowercased()
                guard ["setting", "config", "pref", "option", "store"].contains(where: name.contains), let facts = try? file.resourceValues(forKeys: keys),
                      facts.isDirectory != true, let size = facts.fileSize, size < 1 << 20, let date = facts.contentModificationDate else { continue }
                notes += Memory.shared.notes(of: file, from: date) { read(file) }
            }
        }
        return notes
    }

    private static func read(_ file: URL) -> [(key: String, value: String)] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let tree: Any? = file.pathExtension.lowercased() == "json" ? try? JSONSerialization.jsonObject(with: data) : try? PropertyListSerialization.propertyList(from: data, format: nil)
        var notes: [(key: String, value: String)] = []
        func walk(_ part: Any, _ depth: Int) {
            guard depth < 8, notes.count < 40 else { return }
            if let part = part as? [String: Any] {
                for (key, value) in part.sorted(by: { $0.key < $1.key }) {
                    if let text = value as? String { if weight(of: key) > 0, text.count < 400 { notes.append((key, text)) } } else { walk(value, depth + 1) }
                }
            } else if let part = part as? [Any], part.count < 100 { part.forEach { walk($0, depth + 1) } }
        }
        if let tree { walk(tree, 0) }
        return notes
    }
    /// A file that hasn't changed isn't read again.
    private final class Memory: @unchecked Sendable {
        static let shared = Memory()
        private let lock = NSLock()
        private var known: [String: (date: Date, notes: [(key: String, value: String)])] = [:]
        func notes(of file: URL, from date: Date, read: () -> [(key: String, value: String)]) -> [(key: String, value: String)] {
            if let old = lock.withLock({ known[file.path] }), old.date == date { return old.notes }
            let notes = read()
            lock.withLock { if known.count > 400 { known.removeAll() }; known[file.path] = (date, notes) }
            return notes
        }
    }

    static func chosen(by path: String) -> Source? { shelf(of: path).flatMap { choice(in: notes(of: $0), from: $0) } }

    /// The picture as PNG. The app doesn't run for it.
    static func draw(_ source: Source, of path: String, side: Int) -> Data? {
        let image: NSImage?
        switch source {
        case .own(let name): image = Bundle(path: path)?.image(forResource: name)
        case .file(let file): image = NSImage(contentsOfFile: file)
        }
        guard let image, image.isValid, image.size.width > 0,
              let sheet = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .displayP3),
              let context = NSGraphicsContext(bitmapImageRep: sheet) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        let scale = min(CGFloat(side) / image.size.width, CGFloat(side) / image.size.height), size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: CGRect(x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2, width: size.width, height: size.height))
        context.flushGraphics()
        return sheet.representation(using: .png, properties: [:])
    }
}
