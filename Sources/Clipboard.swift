import AppKit

/// What was copied: a text or a picture.
struct Clip: Identifiable, Equatable {
    enum Kind: String, CaseIterable { case text, link, color, picture, file, folder }

    let id = UUID()
    var text = ""
    /// PNG data of a copied picture.
    var picture: Data?
    var date = Date()
    /// The app where it was copied.
    var app: String?
    var pinned = false
    var files: [URL] = []

    var kind: Kind {
        if let first = files.first { return first.hasDirectoryPath ? .folder:.file }
        if picture != nil { return .picture }
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if Self.hex(line) != nil { return .color }
        if !line.contains(where: \.isWhitespace), let url = URL(string: line), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
           url.host != nil { return .link }
        return .text
    }

    /// The value of a color such as #B9A2FF.
    static func hex(_ text: String) -> UInt32? {
        guard text.count == 7, text.hasPrefix("#") else { return nil }
        let digits = text.dropFirst()
        return digits.allSatisfy(\.isHexDigit) ? UInt32(digits, radix: 16) : nil
    }

    static func == (a: Clip, b: Clip) -> Bool { a.text == b.text && a.picture == b.picture && a.files == b.files }

    /// A copy of a picture for a small card.
    static func small(_ picture: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(picture as CFData, nil) else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: 480] as [CFString: Any]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// Only pinned texts and explicitly pinned file references survive a restart.
@MainActor
final class Clipboard: ObservableObject {
    nonisolated static let limit = 30, pictureLimit = 8

    @Published private(set) var clips: [Clip] = []
    @Published private(set) var recording = false
    /// macOS doesn't let Notchly read the clipboard.
    @Published private(set) var denied = false
    private let board: NSPasteboard
    private let defaults: UserDefaults
    private var lastChange = 0
    private var monitor: Timer?
    struct Policy: Codable,Equatable {
        var limit = Clipboard.limit
        var retention = 0
        var files = false
        var images = true
        var closeAfterCopy = true
        var exclusions: Set<String> = []
    }
    @Published var policy = Policy() {
        didSet {
            if policy != oldValue {
                if let data = try? JSONEncoder().encode(policy) { defaults.set(data,forKey:"kit.policy") }
                prune()
            }
        }
    }
    private var nextPrune = Date.distantPast
    func prune(now:Date = Date()) {
        var remaining = max(1,min(500,policy.limit))
        let next = clips.filter { clip in
            if clip.pinned { return true }
            if remaining <= 0 || !policy.images && clip.picture != nil || !policy.files && !clip.files.isEmpty { return false }
            if policy.retention > 0 && now.timeIntervalSince(clip.date) >= Double(policy.retention) { return false }
            if let path = clip.app,policy.exclusions.contains(path) { return false }
            remaining -= 1; return true
        }
        if next.count != clips.count { clips = next }
        nextPrune = now+30
    }

    init(board: NSPasteboard = .general, defaults: UserDefaults = .standard) {
        self.board = board
        self.defaults = defaults
        if let data = defaults.data(forKey:"kit.policy"),let value = try? JSONDecoder().decode(Policy.self,from:data) { policy = value }
        var pinned = defaults.stringArray(forKey: "kit.pinned") ?? []
        // Notes were a separate tool before 1.6.0. Their text stays available as a pinned card.
        if let notes = defaults.string(forKey: "kit.notes"), !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !defaults.bool(forKey: "kit.notes.moved") {
            pinned.append(notes)
            defaults.set(true, forKey: "kit.notes.moved")
            defaults.set(pinned, forKey: "kit.pinned")
        }
        clips = pinned.map { Clip(text: $0, pinned: true) }
        if let bytes = defaults.data(forKey:"kit.filePins"),let groups = try? JSONDecoder().decode([[URL]].self,from:bytes) {
            clips += groups.filter { !$0.isEmpty && $0.allSatisfy(\.isFileURL) }.map { Clip(text:$0.map(\.lastPathComponent).joined(separator:", "),pinned:true,files:$0) }
        }
        if defaults.bool(forKey: "kit.history") { setRecording(true) }
    }

    /// The switch survives a restart, the history doesn't.
    func setRecording(_ enabled: Bool) {
        monitor?.invalidate()
        monitor = nil
        denied = false
        recording = enabled
        defaults.set(enabled, forKey: "kit.history")
        guard enabled else { clips.removeAll { !$0.pinned }; return }
        lastChange = board.changeCount
        if #available(macOS 15.4, *), board.accessBehavior == .alwaysDeny { return stopDenied() }
        let timer = Timer(timeInterval: 0.8, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        // macOS looks after this timer and the one of the player at the same moment then.
        timer.tolerance = 0.35
        RunLoop.main.add(timer, forMode: .common)
        monitor = timer
    }

    private func stopDenied() {
        setRecording(false)
        denied = true
    }

    /// Adds what was copied since the last look.
    func look() {
        if recording && policy.retention > 0 && nextPrune < Date() { prune() }
        guard recording, lastChange != board.changeCount else { return }
        lastChange = board.changeCount
        let formats = board.types ?? []
        let path = NSWorkspace.shared.frontmostApplication?.bundleURL?.path
        if let path, policy.exclusions.contains(path) { return }
        guard Self.mayKeep(formats,includeFiles:policy.files) else { return }
        var clip = Clip(app:path)
        if formats.contains(.fileURL) {
            guard let files = board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL],!files.isEmpty else { return }
            clip.files = Array(files.prefix(100)); clip.text = clip.files.map(\.lastPathComponent).joined(separator:", ")
        } else if formats.contains(.string) {
            clip.text = board.string(forType: .string) ?? ""
        } else if policy.images {
            clip.picture = Self.picture(on: board)
        }
        if #available(macOS 15.4, *), board.accessBehavior == .alwaysDeny || board.accessBehavior == .ask { return stopDenied() }
        guard board.changeCount == lastChange, clip.text.utf8.count <= 100_000,
              clip.picture != nil || !clip.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        insert(clip)
    }

    /// Passwords and other private things are marked by the app where they were copied. Files belong to the Files page.
    static func mayKeep(_ formats: [NSPasteboard.PasteboardType], includeFiles: Bool = false) -> Bool {
        guard formats.contains(.fileURL) ? includeFiles : (formats.contains(.string) || formats.contains(.png) || formats.contains(.tiff)) else { return false }
        return !formats.contains { type in
            ["transient", "concealed", "autogenerated", "password", "confidential", "sensitive"].contains { type.rawValue.lowercased().contains($0) }
        }
    }

    static func picture(on board: NSPasteboard) -> Data? {
        let limit = 25_000_000
        if let data = board.data(forType: .png), data.count <= limit { return data }
        guard let data = board.data(forType: .tiff), data.count <= limit * 6 else { return nil }
        return NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
    }

    private func insert(_ clip: Clip) {
        guard policy.images || clip.picture == nil, !policy.exclusions.contains(clip.app ?? "") else { return }
        // A pinned card stays where it is.
        guard !clips.contains(where: { $0.pinned && $0 == clip }) else { return }
        let pinned = clips.filter(\.pinned)
        var rest = [clip] + clips.filter { !$0.pinned && $0 != clip }.prefix(max(1,min(500,policy.limit)) - 1)
        // Pictures are big, so fewer of them stay.
        var pictures = 0
        rest.removeAll { item in
            guard item.picture != nil else { return false }
            pictures += 1
            return pictures > Self.pictureLimit
        }
        clips = pinned + rest
    }

    func copy(_ clip: Clip) {
        board.clearContents()
        if !clip.files.isEmpty { board.writeObjects(clip.files as [NSURL]) }
        else if let picture = clip.picture { board.setData(picture, forType: .png) } else { board.setString(clip.text, forType: .string) }
        lastChange = board.changeCount
    }

    /// Something that Notchly itself has made, like a screenshot. The history gets it at once.
    func put(text: String = "", picture: Data? = nil) {
        board.clearContents()
        if let picture { board.setData(picture, forType: .png) } else { board.setString(text, forType: .string) }
        lastChange = board.changeCount
        if recording { insert(Clip(text: text, picture: picture, app: Bundle.main.bundlePath)) }
    }

    /// The editor already placed several representations. Keep those intact.
    func recordedImage(_ png: Data) {
        lastChange = board.changeCount
        guard recording, policy.images,!policy.exclusions.contains(Bundle.main.bundlePath) else { return }
        insert(Clip(picture:png,app:Bundle.main.bundlePath))
    }

    func togglePin(_ clip: Clip) {
        guard clip.picture == nil, let index = clips.firstIndex(where: { $0.id == clip.id }) else { return }
        var item = clips.remove(at: index)
        item.pinned.toggle()
        let pinned = clips.filter(\.pinned)
        // Without the history an unpinned card has nowhere to stay.
        clips = item.pinned || recording ? pinned + [item] + clips.filter { !$0.pinned } : pinned
        savePinned()
    }

    func remove(_ clip: Clip) {
        clips.removeAll { $0.id == clip.id }
        if clip.pinned { savePinned() }
    }

    func clear() { clips.removeAll { !$0.pinned } }

    private func savePinned() {
        defaults.set(clips.filter { $0.pinned && $0.files.isEmpty }.map(\.text),forKey:"kit.pinned")
        let references = clips.filter { $0.pinned && !$0.files.isEmpty }.map(\.files)
        if let data = try? JSONEncoder().encode(references) { defaults.set(data,forKey:"kit.filePins") }
    }

    /// Shows made-up cards in pictures.
    func preview(_ clips: [Clip], recording: Bool) {
        self.clips = clips
        self.recording = recording
    }
}
