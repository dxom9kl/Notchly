import AppKit

/// What was copied: a text or a picture.
struct Clip: Identifiable, Equatable {
    enum Kind: Equatable { case text, link, color, picture }

    let id = UUID()
    var text = ""
    /// PNG data of a copied picture.
    var picture: Data?
    var date = Date()
    /// The app where it was copied.
    var app: String?
    var pinned = false

    var kind: Kind {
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

    static func == (a: Clip, b: Clip) -> Bool { a.text == b.text && a.picture == b.picture }

    /// A copy of a picture for a small card.
    static func small(_ picture: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(picture as CFData, nil) else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: 480] as [CFString: Any]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// Keeps what was copied while Notchly runs. Only pinned texts are saved, because the user asked for them.
@MainActor
final class Clipboard: ObservableObject {
    static let limit = 30, pictureLimit = 8

    @Published private(set) var clips: [Clip] = []
    @Published private(set) var recording = false
    /// macOS doesn't let Notchly read the clipboard.
    @Published private(set) var denied = false
    private let board: NSPasteboard
    private let defaults: UserDefaults
    private var lastChange = 0
    private var monitor: Timer?

    init(board: NSPasteboard = .general, defaults: UserDefaults = .standard) {
        self.board = board
        self.defaults = defaults
        var pinned = defaults.stringArray(forKey: "kit.pinned") ?? []
        // Notes were a separate tool before 1.6.0. Their text stays available as a pinned card.
        if let notes = defaults.string(forKey: "kit.notes"), !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !defaults.bool(forKey: "kit.notes.moved") {
            pinned.append(notes)
            defaults.set(true, forKey: "kit.notes.moved")
            defaults.set(pinned, forKey: "kit.pinned")
        }
        clips = pinned.map { Clip(text: $0, pinned: true) }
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
        guard recording, lastChange != board.changeCount else { return }
        lastChange = board.changeCount
        let formats = board.types ?? []
        guard Self.mayKeep(formats) else { return }
        var clip = Clip(app: NSWorkspace.shared.frontmostApplication?.bundleURL?.path)
        if formats.contains(.string) {
            clip.text = board.string(forType: .string) ?? ""
        } else {
            clip.picture = Self.picture(on: board)
        }
        if #available(macOS 15.4, *), board.accessBehavior == .alwaysDeny || board.accessBehavior == .ask { return stopDenied() }
        guard board.changeCount == lastChange, clip.text.utf8.count <= 100_000,
              clip.picture != nil || !clip.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        insert(clip)
    }

    /// Passwords and other private things are marked by the app where they were copied. Files belong to the Files page.
    static func mayKeep(_ formats: [NSPasteboard.PasteboardType]) -> Bool {
        guard formats.contains(.string) || formats.contains(.png) || formats.contains(.tiff), !formats.contains(.fileURL) else { return false }
        return !formats.contains { type in
            ["transient", "concealed", "autogenerated", "password"].contains { type.rawValue.lowercased().contains($0) }
        }
    }

    static func picture(on board: NSPasteboard) -> Data? {
        let limit = 25_000_000
        if let data = board.data(forType: .png), data.count <= limit { return data }
        guard let data = board.data(forType: .tiff), data.count <= limit * 6 else { return nil }
        return NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
    }

    private func insert(_ clip: Clip) {
        // A pinned card stays where it is.
        guard !clips.contains(where: { $0.pinned && $0 == clip }) else { return }
        let pinned = clips.filter(\.pinned)
        var rest = [clip] + clips.filter { !$0.pinned && $0 != clip }.prefix(Self.limit - 1)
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
        if let picture = clip.picture { board.setData(picture, forType: .png) } else { board.setString(clip.text, forType: .string) }
        lastChange = board.changeCount
    }

    /// Something that Notchly itself has made, like a screenshot. The history gets it at once.
    func put(text: String = "", picture: Data? = nil) {
        board.clearContents()
        if let picture { board.setData(picture, forType: .png) } else { board.setString(text, forType: .string) }
        lastChange = board.changeCount
        if recording { insert(Clip(text: text, picture: picture, app: Bundle.main.bundlePath)) }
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

    private func savePinned() { defaults.set(clips.filter(\.pinned).map(\.text), forKey: "kit.pinned") }

    /// Shows made-up cards in pictures.
    func preview(_ clips: [Clip], recording: Bool) {
        self.clips = clips
        self.recording = recording
    }
}
