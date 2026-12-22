import Foundation

/// Follows the downloads that browsers announce to macOS. The Finder shows the same progress in its windows,
/// so this works with every browser and Notchly doesn't have to look inside the folders.
@MainActor
final class Downloads: ObservableObject {
    struct Item: Identifiable, Equatable {
        let id: Int
        var url: URL
        var done: Int64 = 0
        /// Zero while the size is unknown.
        var total: Int64 = 0
        /// Bytes per second.
        var speed = 0.0

        var name: String { Downloads.finalURL(url).lastPathComponent }
        var share: Double? { total > 0 ? min(1, max(0, Double(done) / Double(total))) : nil }
        var seconds: Double? { total > done && speed > 0 ? Double(total - done) / speed : nil }
    }

    struct File: Equatable {
        let url: URL
        var size: Int64?
    }

    @Published private(set) var items: [Item] = []
    /// Called once for every file that has arrived.
    var finished: (File) -> Void = { _ in }
    var enabled = false {
        didSet {
            guard enabled != oldValue else { return }
            enabled ? listen() : stop()
        }
    }

    private struct Source {
        let progress: Progress
        var item: Item?
        var began: TimeInterval = 0
        var seen: TimeInterval = 0
    }

    private let folders: [URL]
    private let pace: Double
    private var sources: [Int: Source] = [:]
    private var subscribers: [Any] = []
    private var observer: NSObjectProtocol?
    private var timer: Timer?
    private var lastID = 0
    /// What has just arrived, so that two messages about one file make one card.
    private var recent: [String: TimeInterval] = [:]
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(folders: [URL]? = nil, pace: Double = 1) {
        let usual = [.downloadsDirectory, .desktopDirectory, .documentDirectory, .moviesDirectory, .musicDirectory,
                     .picturesDirectory].compactMap { FileManager.default.urls(for: $0, in: .userDomainMask).first }
        // A folder that was moved to another disk is a link. macOS announces files under the real path.
        self.folders = folders ?? Array(Set(usual + usual.map { $0.resolvingSymlinksInPath() }))
        self.pace = pace
    }

    /// The progress of all downloads together, or nil when no size is known.
    var share: Double? {
        let known = items.filter { $0.total > 0 }
        let total = known.reduce(0) { $0 + Double($1.total) }
        return total > 0 ? min(1, known.reduce(0) { $0 + Double($1.done) } / total) : nil
    }

    func cancel(_ item: Item) { sources[item.id]?.progress.cancel() }

    private func listen() {
        subscribers = folders.map { folder in
            Progress.addSubscriber(forFileURL: folder) { [weak self] progress in
                let id = Self.onMain { self?.follow(progress) }
                return { [weak self] in Self.onMain { if let id { self?.end(id) } } }
            }
        }
        // Browsers send this for the Downloads folder in the Dock. It knows the final name of the file.
        observer = DistributedNotificationCenter.default().addObserver(
            forName: .init("com.apple.DownloadFileFinished"), object: nil, queue: .main) { [weak self] note in
            guard let path = note.object as? String, path.hasPrefix("/") else { return }
            MainActor.assumeIsolated { self?.arrived(URL(fileURLWithPath: path)) }
        }
    }

    private func stop() {
        subscribers.forEach(Progress.removeSubscriber)
        subscribers = []
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        sources = [:]
        look()
    }

    private nonisolated static func onMain<T: Sendable>(_ work: @MainActor () -> T) -> T {
        Thread.isMainThread ? MainActor.assumeIsolated(work) : DispatchQueue.main.sync { MainActor.assumeIsolated(work) }
    }

    /// Starts to follow one download. Its name and kind arrive a moment later.
    @discardableResult
    func follow(_ progress: Progress) -> Int {
        lastID += 1
        sources[lastID] = Source(progress: progress)
        if timer == nil {
            let timer = Timer(timeInterval: 0.25 * pace, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.look() }
            }
            timer.tolerance = 0.05 * pace
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        return lastID
    }

    private func look() {
        for (id, source) in sources { sources[id] = refreshed(source, id: id) }
        let next = sources.sorted { $0.key < $1.key }.compactMap(\.value.item)
        if next != items { items = next }
        if sources.isEmpty {
            timer?.invalidate()
            timer = nil
        }
    }

    private func refreshed(_ old: Source, id: Int) -> Source {
        var source = old
        let progress = source.progress
        // macOS sends the name and the kind of another program's download only after this question.
        _ = progress.userInfo
        // Copying and unpacking are announced in the same way.
        guard progress.fileOperationKind == .downloading, let url = progress.fileURL else { return source }
        var item = source.item ?? Item(id: id, url: url)
        let now = now, done = progress.completedUnitCount, passed = now - source.seen
        if source.item == nil {
            source.began = now
        } else if passed > 0 {
            let speed = max(0, Double(done - item.done)) / passed
            // The amount grows in jumps. This is the average since the beginning, later that of the last seconds.
            item.speed += (speed - item.speed) * min(1, passed / min(4, now - source.began))
        }
        item.url = url
        item.done = done
        item.total = max(0, progress.totalUnitCount)
        source.item = item
        source.seen = now
        return source
    }

    /// The browser has stopped announcing: the file is ready or the download was cancelled.
    func end(_ id: Int) {
        guard let source = sources[id] else { return }
        let last = refreshed(source, id: id).item
        sources[id] = nil
        look()
        guard let last, last.total > 0, last.done >= last.total, !source.progress.isCancelled else { return }
        // Most browsers also report the final name. This is for the others.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2 * pace) { [weak self] in
            self?.arrived(Self.finalURL(last.url), size: last.total)
        }
    }

    func arrived(_ url: URL, size: Int64? = nil) {
        recent = recent.filter { now - $0.value < 10 * pace }
        guard enabled, recent[url.path] == nil, FileManager.default.fileExists(atPath: url.path) else { return }
        recent[url.path] = now
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        finished(File(url: url, size: values?.fileSize.map(Int64.init) ?? size))
    }

    /// Browsers add their own ending while a file is incomplete.
    nonisolated static func finalURL(_ url: URL) -> URL {
        ["crdownload", "download", "part", "partial", "opdownload"].contains(url.pathExtension.lowercased())
            ? url.deletingPathExtension() : url
    }

    /// Shows made-up downloads in pictures.
    func preview(_ items: [Item]) { self.items = items }
}
