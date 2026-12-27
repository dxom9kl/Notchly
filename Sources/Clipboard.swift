import AppKit
import ImageIO

/// Snapshot the owner’s bytes while the pasteboard is valid. A single worker
/// bounds peak bitmap memory and preserves the order of repeated pastes/drops.
enum ClipboardImage: Sendable {
    case png(Data), tiff(Data)

    private static let worker = DispatchQueue(label:"Notchly.clipboard.images",qos:.userInitiated,autoreleaseFrequency:.workItem)

    @discardableResult
    func process<T:Sendable>(_ transform:@escaping @Sendable (Data) -> T?,
                             completion:@escaping @MainActor @Sendable (T?) -> Void) -> DispatchWorkItem {
        let work = DispatchWorkItem {
            let result = pngData().flatMap(transform)
            DispatchQueue.main.async { completion(result) }
        }
        Self.worker.async(execute:work)
        return work
    }

    /// Keep a file transfer made just after a picture behind that picture.
    static func afterPending(_ completion:@escaping @MainActor @Sendable () -> Void) {
        worker.async { DispatchQueue.main.async { completion() } }
    }

    private func pngData() -> Data? {
        switch self {
        case .png(let data): return data
        case .tiff(let data):
            let result = NSMutableData()
            guard let source = CGImageSourceCreateWithData(data as CFData,nil),
                  let metadata = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
                  let width = metadata[kCGImagePropertyPixelWidth] as? Int,let height = metadata[kCGImagePropertyPixelHeight] as? Int,
                  (1...32_768).contains(width),(1...32_768).contains(height),width*height <= 34_000_000,
                  let pixels = CGImageSourceCreateImageAtIndex(source,0,[kCGImageSourceShouldCache:false] as CFDictionary),
                  let output = CGImageDestinationCreateWithData(result,"public.png" as CFString,1,nil) else { return nil }
            let dpi = metadata.filter { $0.key == kCGImagePropertyDPIWidth || $0.key == kCGImagePropertyDPIHeight }
            CGImageDestinationAddImage(output,pixels,dpi as CFDictionary)
            return CGImageDestinationFinalize(output) ? result as Data : nil
        }
    }
}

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
    var category:UUID?
    var canPin:Bool { picture == nil && text.utf8.count <= 100_000 }

    func matches(query:String,kind:Kind?,category:UUID?,pinnedOnly:Bool) -> Bool {
        guard (!pinnedOnly || pinned),category == nil || self.category == category,
              kind == nil || self.kind == kind else { return false }
        return query.isEmpty || text.localizedStandardContains(query) ||
            (app as NSString?)?.lastPathComponent.localizedStandardContains(query) == true
    }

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

    nonisolated static let imageBudget = 64_000_000
    private var pressure: DispatchSourceMemoryPressure?

    static let previews:NSCache<NSUUID,CGImage> = {
        let store = NSCache<NSUUID,CGImage>()
        store.countLimit = Clipboard.pictureLimit
        return store
    }()
    @Published private(set) var clips: [Clip] = [] {
        didSet {
            for item in oldValue where item.picture != nil && !clips.contains(where:{ $0.id == item.id }) {
                Self.previews.removeObject(forKey:item.id as NSUUID)
            }
        }
    }
    @Published private(set) var recording = false
    @Published private(set) var paused = false
    @Published private(set) var missing:UUID?
    struct Group:Identifiable,Codable,Equatable {
        let id:UUID
        var title:String
    }
    private struct PinInfo:Codable {
        let date:Date
        let app:String?
        let category:UUID?
    }
    @Published private(set) var groups:[Group] = []
    @Published var privatePreview = false {
        didSet { defaults.set(privatePreview,forKey:"kit.privatePreview") }
    }
    private var recent:UUID?
    var latest:Clip? {
        if let recent,let entry = clips.first(where:{ $0.id == recent }) { return entry }
        // A pinned card may be weeks old.
        return clips.filter { !$0.pinned }.max(by:{ $0.date < $1.date })
    }
    var collecting:Bool { recording && !paused }
    private var frontApp:() -> String? = { NSWorkspace.shared.frontmostApplication?.bundleURL?.path }
    private var activation:NSObjectProtocol?
    private var excludedInFront = false
    private var excludedIDs = Set<String>()
    /// macOS doesn't let Notchly read the clipboard.
    @Published private(set) var denied = false
    private let board: NSPasteboard
    private let defaults: UserDefaults
    private var conversion:DispatchWorkItem?
    private var lastChange = 0 {
        didSet { if lastChange != oldValue { cancelConversion() } }
    }
    private func cancelConversion() {
        conversion?.cancel()
        conversion = nil
    }
    var copyGeneration:Int { lastChange }
    func stillOwnsCopy(_ generation:Int) -> Bool {
        lastChange == generation && board.changeCount == generation
    }
    nonisolated static func mayPaste(chosen:pid_t,current:pid_t,secure:Bool,trusted:Bool,changed:Bool) -> Bool {
        chosen > 0 && chosen != getpid() && chosen == current && !secure && trusted && !changed
    }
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
                if !policy.images || policy.exclusions != oldValue.exclusions { cancelConversion() }
                if let data = try? JSONEncoder().encode(policy) { defaults.set(data,forKey:"kit.policy") }
                if policy.exclusions != oldValue.exclusions { refreshExclusions() }
                prune()
                if paused { watchExpiry() }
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

    init(board: NSPasteboard = .general, defaults: UserDefaults = .standard,frontApp:(() -> String?)? = nil) {
        self.board = board
        self.defaults = defaults
        if let frontApp { self.frontApp = frontApp }
        privatePreview = defaults.bool(forKey:"kit.privatePreview")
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
        if let bytes = defaults.data(forKey:"kit.categories"),
           let stored = try? JSONDecoder().decode([Group].self,from:bytes) {
            groups = Array(stored.prefix(30))
        }
        if let bytes = defaults.data(forKey:"kit.pinInfo"),
           let info = try? JSONDecoder().decode([PinInfo].self,from:bytes),info.count == clips.count {
            for i in clips.indices {
                clips[i].date = info[i].date
                clips[i].app = info[i].app
                if groups.contains(where:{ $0.id == info[i].category }) { clips[i].category = info[i].category }
            }
        }
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        pressure.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.releaseImages(critical: self.pressure?.data.contains(.critical) == true)
            }
        }
        self.pressure = pressure
        pressure.resume()
        refreshExclusions()
        if defaults.bool(forKey: "kit.history") {
            recording = true
            paused = defaults.bool(forKey:"kit.paused")
            if paused { watchExpiry() } else { start() }
        }
    }

    /// The switch survives a restart, the history doesn't.
    func setRecording(_ enabled: Bool) {
        stopTimer()
        denied = false
        recording = enabled
        paused = false
        defaults.set(false,forKey:"kit.paused")
        defaults.set(enabled, forKey: "kit.history")
        guard enabled else { clear(); return }
        start()
    }

    func pause(_ paused:Bool) {
        guard recording,self.paused != paused else { return }
        stopTimer()
        self.paused = paused
        defaults.set(paused,forKey:"kit.paused")
        if paused { watchExpiry() } else { prune(); start() }
    }

    private func watchExpiry() {
        monitor?.invalidate()
        monitor = nil
        guard paused,policy.retention > 0,clips.contains(where:{ !$0.pinned }) else { return }
        let timer = Timer(timeInterval:30,repeats:true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self,self.paused else { timer.invalidate();return }
                self.prune()
                if !self.clips.contains(where:{ !$0.pinned }) { timer.invalidate() }
            }
        }
        timer.tolerance = 3
        RunLoop.main.add(timer,forMode:.common)
        monitor = timer
    }

    private func stopTimer() {
        cancelConversion()
        monitor?.invalidate()
        monitor = nil
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        activation = nil
    }
    deinit {
        conversion?.cancel()
        monitor?.invalidate()
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
    }

    private func refreshExclusions() {
        excludedIDs = Set(policy.exclusions.compactMap { Bundle(path:$0)?.bundleIdentifier })
        excludedInFront = !policy.exclusions.isEmpty && frontApp().map(policy.exclusions.contains) == true
        if collecting { lastChange = board.changeCount }
    }
    func frontChanged(to path:String?) {
        guard collecting,!policy.exclusions.isEmpty else { return }
        let exclude = path.map(policy.exclusions.contains) ?? true
        // Do not attribute a copy made just before a fast app switch to
        // the newly active app during the next polling interval.
        if excludedInFront || exclude { lastChange = board.changeCount }
        excludedInFront = exclude
    }
    private func start() {
        refreshExclusions()
        lastChange = board.changeCount
        if #available(macOS 15.4, *), board.accessBehavior == .alwaysDeny { return stopDenied() }
        activation = NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didActivateApplicationNotification,
            object:nil,queue:.main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated { self?.frontChanged(to:app?.bundleURL?.path) }
            }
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
        guard collecting, lastChange != board.changeCount else { return }
        lastChange = board.changeCount
        let path = frontApp()
        if !policy.exclusions.isEmpty && (excludedInFront || path.map(policy.exclusions.contains) != false) { return }
        if #available(macOS 15.4,*),board.accessBehavior == .alwaysDeny { return stopDenied() }
        // Check all representation types (including subsequent items)
        // before requesting text, file URLs or pixels from the owner.
        let formats = board.types ?? []
        guard Self.mayKeep(formats,includeFiles:policy.files) else { return }
        if let items = board.pasteboardItems {
            guard items.count <= 100,!items.contains(where:{ Self.protected($0.types) }) else { return }
            let source = NSPasteboard.PasteboardType("org.nspasteboard.source")
            for item in items where !excludedIDs.isEmpty && item.types.contains(source) {
                if let id = item.string(forType:source),excludedIDs.contains(id) { return }
            }
        }
        guard board.changeCount == lastChange else { return }
        var clip = Clip(app:path)
        var image:ClipboardImage?
        if formats.contains(.fileURL) {
            guard let files = board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL],!files.isEmpty else { return }
            clip.files = Array(files.prefix(100)); clip.text = clip.files.map(\.lastPathComponent).joined(separator:", ")
        } else if formats.contains(.string) {
            clip.text = board.string(forType: .string) ?? ""
        } else if policy.images {
            image = Self.picture(on: board)
        }
        if #available(macOS 15.4, *), board.accessBehavior == .alwaysDeny || board.accessBehavior == .ask { return stopDenied() }
        guard board.changeCount == lastChange else { return }
        if let image {
            switch image {
            case .png(let png): clip.picture = png
            case .tiff:
                let generation = lastChange
                conversion = image.process({ $0 }) { [weak self] bytes in
                    guard let self, conversion != nil, lastChange == generation else { return }
                    conversion = nil
                    guard let bytes, stillOwnsCopy(generation) else { return }
                    if #available(macOS 15.4,*),board.accessBehavior == .alwaysDeny || board.accessBehavior == .ask { return stopDenied() }
                    insert(Clip(picture:bytes,app:path))
                }
                return
            }
        }
        guard clip.text.utf8.count <= 100_000,
              clip.picture != nil || !clip.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        insert(clip)
    }

    /// Passwords and other private things are marked by the app where they were copied. Files belong to the Files page.
    static func mayKeep(_ formats: [NSPasteboard.PasteboardType], includeFiles: Bool = false) -> Bool {
        guard formats.contains(.fileURL) ? includeFiles : (formats.contains(.string) || formats.contains(.png) || formats.contains(.tiff)) else { return false }
        return !protected(formats)
    }
    static func protected(_ formats:[NSPasteboard.PasteboardType]) -> Bool {
        formats.contains { type in
            ["transient", "concealed", "autogenerated", "password", "confidential", "sensitive", "keepass", "bitwarden"].contains { type.rawValue.lowercased().contains($0) }
        }
    }

    static func picture(on board: NSPasteboard) -> ClipboardImage? {
        let limit = 25_000_000
        if let data = board.data(forType: .png), data.count <= limit { return .png(data) }
        guard let data = board.data(forType: .tiff), data.count <= limit * 6 else { return nil }
        return .tiff(data)
    }

    private func insert(_ clip: Clip) {
        guard collecting,policy.images || clip.picture == nil,!policy.exclusions.contains(clip.app ?? ""),
              (clip.picture?.count ?? 0) <= 25_000_000,clip.text.utf8.count <= 100_000 else { return }
        // A pinned card stays where it is, but the latest-copy widget
        // should still reflect the user's actual last copy.
        if let pinned = clips.first(where:{ $0.pinned && $0 == clip }) {
            recent = pinned.id
            objectWillChange.send()
            return
        }
        recent = clip.id
        let pinned = clips.filter(\.pinned)
        var rest = [clip] + clips.filter { !$0.pinned && $0 != clip }.prefix(max(1,min(500,policy.limit)) - 1)
        Self.trimImages(&rest, budget: Self.imageBudget)
        clips = pinned + rest
    }

    /// Keep the newest pictures first. Text, file references and pins have their own policy.
    nonisolated static func trimImages(_ history: inout [Clip], budget: Int) {
        var remaining = budget, slots = pictureLimit
        history.removeAll { clip in
            guard !clip.pinned, let bytes = clip.picture?.count else { return false }
            guard slots > 0, bytes <= remaining else { return true }
            remaining -= bytes
            slots -= 1
            return false
        }
    }

    func releaseImages(critical: Bool) {
        Self.previews.removeAllObjects()
        guard critical else { return }
        var kept = clips
        Self.trimImages(&kept, budget: 25_000_000)
        if kept.count != clips.count { clips = kept }
    }

    @discardableResult
    func copy(_ clip: Clip) -> Bool {
        // Missing references must not destroy the previous pasteboard.
        guard clip.files.allSatisfy({ $0.isFileURL && FileManager.default.fileExists(atPath:$0.path) }) else {
            missing = clip.id
            return false
        }
        board.clearContents()
        let success:Bool
        if !clip.files.isEmpty { success = board.writeObjects(clip.files as [NSURL]) }
        else if let picture = clip.picture { success = board.setData(picture, forType: .png) }
        else { success = board.setString(clip.text, forType: .string) }
        lastChange = board.changeCount
        if success { recent = clip.id }
        missing = success ? nil:clip.id
        return success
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
        guard clip.canPin, let index = clips.firstIndex(where: { $0.id == clip.id }) else { return }
        var item = clips.remove(at: index)
        item.pinned.toggle()
        item.category = nil
        let pinned = clips.filter(\.pinned)
        // Without the history an unpinned card has nowhere to stay.
        clips = item.pinned || recording ? pinned + [item] + clips.filter { !$0.pinned } : pinned
        savePinned()
    }

    func remove(_ clip: Clip) {
        clips.removeAll { $0.id == clip.id }
        if clip.pinned { savePinned() }
    }

    func clear() { cancelConversion(); clips.removeAll { !$0.pinned };missing = nil }
    func eraseAll() {
        cancelConversion()
        clips.removeAll()
        missing = nil
        recent = nil
        groups = []
        savePinned()
    }

    @discardableResult
    func group(_ title:String,renaming id:UUID? = nil) -> UUID? {
        let value = String(title.trimmingCharacters(in:.whitespacesAndNewlines).prefix(38))
        guard !value.isEmpty,!groups.contains(where:{ $0.id != id && $0.title.localizedCaseInsensitiveCompare(value) == .orderedSame }) else { return nil }
        let key = id ?? UUID()
        if let id {
            guard let index = groups.firstIndex(where:{ $0.id == id }) else { return nil }
            groups[index].title = value
        } else {
            guard groups.count < 30 else { return nil }
            groups.append(.init(id:key,title:value))
        }
        savePinned()
        return key
    }
    func deleteGroup(_ id:UUID) {
        groups.removeAll { $0.id == id }
        for i in clips.indices where clips[i].category == id { clips[i].category = nil }
        savePinned()
    }
    func assign(_ clip:Clip,to category:UUID?) {
        guard clip.canPin,category == nil || groups.contains(where:{ $0.id == category }),
              let i = clips.firstIndex(where:{ $0.id == clip.id }) else { return }
        var item = clips.remove(at:i)
        item.category = category
        if category != nil { item.pinned = true }
        clips.insert(item,at:item.pinned ? 0:i)
        savePinned()
    }
    func search(_ query:String,kind:Clip.Kind? = nil,group:UUID? = nil,pinned:Bool = false) -> [Clip] {
        let text = query.trimmingCharacters(in:.whitespacesAndNewlines)
        return clips.filter { $0.matches(query:text,kind:kind,category:group,pinnedOnly:pinned) }
    }
    @discardableResult
    func editText(_ clip:Clip,as text:String) -> Bool {
        guard clip.pinned,clip.files.isEmpty,clip.picture == nil,text.utf8.count <= 100_000,
              !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              !clips.contains(where:{ $0.id != clip.id && $0.pinned && $0.text == text }),
              let i = clips.firstIndex(where:{ $0.id == clip.id && $0.pinned }) else { return false }
        clips[i].text = text
        clips.removeAll { !$0.pinned && $0.text == text && $0.files.isEmpty && $0.picture == nil }
        savePinned()
        return true
    }

    private func savePinned() {
        defaults.set(clips.filter { $0.pinned && $0.files.isEmpty }.map(\.text),forKey:"kit.pinned")
        let references = clips.filter { $0.pinned && !$0.files.isEmpty }.map(\.files)
        if let data = try? JSONEncoder().encode(references) { defaults.set(data,forKey:"kit.filePins") }
        // Retain legacy keys for downgrade compatibility. Metadata follows
        // exactly the order those two keys are loaded in.
        let ordered = clips.filter { $0.pinned && $0.files.isEmpty } + clips.filter { $0.pinned && !$0.files.isEmpty }
        let info = ordered.map { PinInfo(date:$0.date,app:$0.app,category:$0.category) }
        if let data = try? JSONEncoder().encode(info) { defaults.set(data,forKey:"kit.pinInfo") }
        if let data = try? JSONEncoder().encode(groups) { defaults.set(data,forKey:"kit.categories") }
    }

    /// Shows made-up cards in pictures.
    func preview(_ clips: [Clip], recording: Bool) {
        self.clips = clips
        self.recording = recording
    }
}
