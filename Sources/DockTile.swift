import AppKit

/// Some apps draw their own icon for the Dock: ChatGPT lets people choose one, for example. Their file keeps the usual icon, and macOS tells
/// nobody about the new one. So Notchly does what macOS does and lets the plug-in draw that the app brings for this.
/// It runs in a program of its own (`Helpers/DockTile.swift`), which gets none of the permissions of Notchly.
/// Apps without a plug-in may bring several icons and note the chosen one in their settings (`SpareIcon`).
enum DockTile {
    static let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/NotchlyDockTile")

    /// Whether the app can have another icon in the Dock than its file.
    static func isChanged(by path: String) -> Bool {
        FileManager.default.isExecutableFile(atPath: helper.path) && isDrawn(by: path) || SpareIcon.shelf(of: path) != nil
    }
    static func picture(_ path: String, side: Int) -> Data? {
        if isDrawn(by: path), let picture = draw(path, side: side) { return picture }
        return SpareIcon.chosen(by: path).flatMap { SpareIcon.draw($0, of: path, side: side) }
    }

    /// Whether the app brings such a plug-in.
    static func isDrawn(by path: String) -> Bool {
        guard let name = Bundle(path: path)?.object(forInfoDictionaryKey: "NSDockTilePlugIn") as? String, !name.isEmpty, !name.contains("/") else { return false }
        return FileManager.default.fileExists(atPath: path + "/Contents/PlugIns/" + name)
    }

    /// The picture as PNG, or nothing if the app keeps its usual icon. Waits for the program, so it belongs in the background.
    static func draw(_ path: String, side: Int, with helper: URL = helper, patience: TimeInterval = 4) -> Data? {
        // Without this the program would act in the name of Notchly, and its plug-in could use everything that people allowed Notchly.
        typealias Disclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim") else { return nil }
        var attributes: posix_spawnattr_t?, actions: posix_spawn_file_actions_t?, ends: [Int32] = [0, 0]
        guard posix_spawnattr_init(&attributes) == 0 else { return nil }
        defer { posix_spawnattr_destroy(&attributes) }
        guard unsafeBitCast(symbol, to: Disclaim.self)(&attributes, 1) == 0,
              posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0,
              posix_spawn_file_actions_init(&actions) == 0 else { return nil }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard pipe(&ends) == 0 else { return nil }
        defer { close(ends[0]) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, ends[1], 1)
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
        let program = helper.path, request: [String] = [program, path, String(side)]
        var words: [UnsafeMutablePointer<CChar>?] = request.map { strdup($0) }
        var surroundings: [UnsafeMutablePointer<CChar>?] = ProcessInfo.processInfo.environment.map { strdup($0 + "=" + $1) }
        defer { (words + surroundings).forEach { free($0) } }
        words.append(nil)
        surroundings.append(nil)
        var process: pid_t = 0
        let started = posix_spawn(&process, program, &actions, &attributes, &words, &surroundings) == 0
        close(ends[1])
        guard started else { return nil }

        // A plug-in that hangs doesn't stay, and one that never stops writing neither.
        let end = ProcessInfo.processInfo.systemUptime + patience
        func left() -> TimeInterval { end - ProcessInfo.processInfo.systemUptime }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65_536), complete = false
        while left() > 0, data.count < 8 << 20 {
            var look = pollfd(fd: ends[0], events: Int16(POLLIN), revents: 0)
            guard poll(&look, 1, Int32(max(1, left() * 1000))) > 0 else { continue }
            let count = read(ends[0], &buffer, buffer.count)
            if count <= 0 { complete = count == 0; break }
            data.append(buffer, count: count)
        }
        var status: Int32 = -1
        while complete, left() > 0 {
            if waitpid(process, &status, WNOHANG) != 0 { return status == 0 && !data.isEmpty ? data : nil }
            usleep(5_000)
        }
        kill(process, SIGKILL)
        waitpid(process, &status, 0)
        return nil
    }

    /// Everything that a new picture can come from. As long as it stays the same, nobody has to draw again.
    struct Sign: Equatable {
        var app: Date?, choice = "", look = "", day = 0
    }

    static func sign(of path: String) -> Sign {
        var sign = Sign(app: version(of: path))
        sign.day = Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0
        sign.look = ["AppleInterfaceStyle", "AppleIconAppearanceTheme"].map { UserDefaults.standard.string(forKey: $0) ?? "-" }.joined(separator: " ")
        if isDrawn(by: path), let id = Bundle(path: path)?.bundleIdentifier { sign.choice = choice(of: id) }
        if let spare = SpareIcon.chosen(by: path) { sign.choice += "\n\(spare)" }
        return sign
    }

    /// What the settings of the app say about its icon. Everything else in them is none of our business.
    static func choice(of id: String) -> String {
        // macOS asks people before one app may look into the container of another. It's not worth such a question.
        let container = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Containers/" + id)
        guard !FileManager.default.fileExists(atPath: container.path),
              let keys = CFPreferencesCopyKeyList(id as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String] else { return "" }
        let wanted = keys.filter { $0.localizedCaseInsensitiveContains("icon") }.sorted()
        return wanted.map { "\($0)=\(CFPreferencesCopyValue($0 as CFString, id as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost).map { "\($0)" } ?? "")" }
            .joined(separator: "\n")
    }

    /// Changes with an update, and when somebody gives the app another icon in the Finder.
    static func version(of path: String) -> Date? {
        [path, path + "/Contents/Info.plist"].compactMap { try? FileManager.default.attributesOfItem(atPath: $0)[.modificationDate] as? Date }.max()
    }
}

/// Keeps the icons that apps draw themselves up to date.
@MainActor
final class DockTiles {
    private struct Known {
        var side: Int
        var sign = DockTile.Sign()
        var picture: NSImage? = nil
        var isDrawing = false
        /// Whether somebody has looked if the app can have another icon at all.
        var isSure = false
    }
    typealias Artist = @Sendable (_ path: String, _ side: Int) -> Data?
    /// Something looks different now.
    var changed: () -> Void = {}
    /// Only apps that can have another icon are in here.
    private var known: [String: Known] = [:]
    private var plain = Set<String>()
    private var watching: Task<Void, Never>?
    private let draw: Artist, sign: @Sendable (String) -> DockTile.Sign, isDrawn: @Sendable (String) -> Bool

    init(isDrawn: @escaping @Sendable (String) -> Bool = { DockTile.isChanged(by: $0) },
         sign: @escaping @Sendable (String) -> DockTile.Sign = { DockTile.sign(of: $0) },
         draw: @escaping Artist = { DockTile.picture($0, side: $1) }) {
        self.isDrawn = isDrawn
        self.sign = sign
        self.draw = draw
    }

    /// The picture that the app draws itself, once it is there.
    func picture(_ path: String, side: Int) -> NSImage? {
        if plain.contains(path) { return nil }
        if known[path] == nil {
            known[path] = Known(side: side)
            look(at: path, always: true)
        } else if known[path]?.side != side {
            known[path]?.side = side
            look(at: path, always: true)
        }
        return known[path]?.picture
    }

    /// What the Dock shows for the app now, if that isn't its usual icon. For places with a size of their own.
    func current(_ path: String) -> NSImage? { known[path]?.picture }

    /// An update may bring other icons or take them away.
    func forget(_ path: String) {
        plain.remove(path)
        known[path] = nil
    }

    func look() { known.keys.forEach { look(at: $0) } }

    /// People choose the icon in the app itself. So its settings matter only while it's in front, and once more when it isn't any longer.
    func follow(_ front: String?) {
        watching?.cancel()
        let left = known.keys.filter { $0 != front }
        watching = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            left.forEach { self?.look(at: $0) }
            guard let front, self?.known[front] != nil else { return }
            while !Task.isCancelled {
                self?.look(at: front)
                do { try await Task.sleep(for: .seconds(1.5), tolerance: .seconds(0.4)) } catch { return }
            }
        }
    }

    func stop() {
        watching?.cancel()
        watching = nil
        known.removeAll()
        plain.removeAll()
    }

    private func look(at path: String, always: Bool = false) {
        guard let entry = known[path], !entry.isDrawing else { return }
        let sign = sign, draw = draw, side = entry.side, isDrawn = entry.isSure ? { _ in true } : isDrawn
        known[path]?.isDrawing = true
        Task { [weak self] in
            let (own, now) = await Task.detached(priority: .utility) { isDrawn(path) ? (true, sign(path)) : (false, DockTile.Sign()) }.value
            guard let self, known[path] != nil else { return }
            // Most apps only have the icon of their file, and nobody has to look there again.
            guard own else { known[path] = nil; plain.insert(path); return }
            known[path]?.isSure = true
            guard always || now != known[path]?.sign else { known[path]?.isDrawing = false; return }
            let data = await Task.detached(priority: .utility) { draw(path, side) }.value
            guard let old = known[path] else { return }
            let picture = data.flatMap(NSBitmapImageRep.init(data:)).map { sheet in
                let image = NSImage(size: NSSize(width: side / 2, height: side / 2))
                sheet.size = image.size
                image.addRepresentation(sheet)
                return image
            }
            known[path] = Known(side: old.side, sign: now, picture: picture, isSure: true)
            if picture != nil || old.picture != nil { changed() }
            // The size may have changed meanwhile.
            if old.side != side { look(at: path, always: true) }
        }
    }
}
