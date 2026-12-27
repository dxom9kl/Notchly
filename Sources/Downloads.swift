import CoreServices
import Foundation

/// Finder publishes iCloud hydration and browser downloads with the same operation kind.
/// A file being downloaded *from* iCloud is different from a new file saved *into* iCloud.
enum DownloadOrigin {
    case missing, local, browser, synced, fetching

    static func inspect(_ url: URL) -> Self {
        // Progress can reuse a URL whose resource values describe the placeholder.
        let file = URL(fileURLWithPath: url.path, isDirectory: false)
        guard let info = try? file.resourceValues(forKeys: [
            .isRegularFileKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .ubiquitousItemIsDownloadingKey,
            .ubiquitousItemIsUploadingKey, .ubiquitousItemIsUploadedKey
        ]) else { return .missing }
        if info.ubiquitousItemIsDownloading == true || info.ubiquitousItemDownloadingStatus == .notDownloaded {
            return .fetching
        }
        guard info.isUbiquitousItem == true || info.ubiquitousItemDownloadingStatus != nil else { return .local }
        // A browser may report the final name right away. Check only the type and
        // time of the download. Never read a referrer or follow a source URL.
        if let properties = try? file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties,
           properties[kLSQuarantineTypeKey as String] as? String == kLSQuarantineTypeWebDownload as String,
           let stamp = properties[kLSQuarantineTimeStampKey as String] as? Date,
           (-120...5).contains(stamp.timeIntervalSinceNow) { return .browser }
        if info.ubiquitousItemIsUploading == true ||
            (info.ubiquitousItemIsUploaded == false && info.ubiquitousItemDownloadingStatus == .current) { return .local }
        return .synced
    }

    func allows(_ url: URL, fromBrowser: Bool) -> Bool {
        if url.lastPathComponent.hasPrefix("."), url.pathExtension.lowercased() == "icloud" { return false }
        switch self {
        case .fetching: return false
        case .synced, .missing: return fromBrowser
        case .local, .browser: return true
        }
    }
}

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
            if onTransfer == nil { enabled ? listen() : stop() }
            else { publish() }
        }
    }
    /// Share the existing Progress subscriptions with Awake. A disabled shelf
    /// stays empty and never receives completion cards or new file references.
    var onTransfer: (([Int:Int64]) -> Void)? {
        didSet {
            if !enabled && oldValue == nil && onTransfer != nil { listen() }
            if !enabled && oldValue != nil && onTransfer == nil { stop() }
            else if onTransfer != nil {
                for id in sources.keys {
                    guard let source = sources[id] else { continue }
                    sources[id]?.paused = source.progress.isPaused || source.progress.isCancelled
                }
                publish()
            }
        }
    }

    private struct Source {
        let progress: Progress
        var item: Item?
        var checked: URL?
        var origin: DownloadOrigin?
        var retryAt = TimeInterval.infinity
        var retries = 0
        var browserTarget: URL?
        var began: TimeInterval = 0
        var seen: TimeInterval = 0
        var paused = false
    }

    private let folders: [URL]
    private let pace: Double
    private let inspect: @Sendable (URL) -> DownloadOrigin
    private let metadata = DispatchQueue(label: "Notchly.DownloadMetadata", qos: .utility)
    // A slow File Provider lookup must not queue a fresh browser transfer behind it.
    private let browserMetadata = DispatchQueue(label: "Notchly.BrowserMetadata", qos: .userInitiated)
    private var generation = 0
    private var sources: [Int: Source] = [:]
    private var subscribers: [Any] = []
    private var observer: NSObjectProtocol?
    private var timer: Timer?
    var sampling: Bool { timer != nil }
    private var lastID = 0
    /// What has just arrived, so that two messages about one file make one card.
    private var recent: [String: TimeInterval] = [:]
    /// A browser may rename a file and unpublish a size-less transfer before
    /// the Dock notification with the final path is delivered.
    private var browserTargets: [String: TimeInterval] = [:]
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(folders: [URL]? = nil, pace: Double = 1,
         inspect: @escaping @Sendable (URL) -> DownloadOrigin = { DownloadOrigin.inspect($0) }) {
        let usual = [.downloadsDirectory, .desktopDirectory, .documentDirectory, .moviesDirectory, .musicDirectory,
                     .picturesDirectory].compactMap { FileManager.default.urls(for: $0, in: .userDomainMask).first }
        // A folder that was moved to another disk is a link. macOS announces files under the real path.
        self.folders = folders ?? Array(Set(usual + usual.map { $0.resolvingSymlinksInPath() }))
        self.pace = pace
        self.inspect = inspect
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
        generation += 1
        subscribers.forEach(Progress.removeSubscriber)
        subscribers = []
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        sources = [:]
        browserTargets.removeAll()
        look()
    }

    private nonisolated static func onMain<T: Sendable>(_ work: @MainActor () -> T) -> T {
        Thread.isMainThread ? MainActor.assumeIsolated(work) : DispatchQueue.main.sync { MainActor.assumeIsolated(work) }
    }

    /// Starts to follow one download. Its name and kind arrive a moment later.
    @discardableResult
    func follow(_ progress: Progress) -> Int {
        lastID += 1
        let id = lastID
        sources[id] = Source(progress: progress)
        // Let the Progress subscriber return before asking the publisher for
        // userInfo. The timer only has to sample subsequent byte counts.
        DispatchQueue.main.async { [weak self] in self?.refresh(id) }
        if timer == nil {
            let timer = Timer(timeInterval: 0.25 * pace, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.look() }
            }
            timer.tolerance = 0.05 * pace
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        return id
    }

    private func refresh(_ id: Int) {
        guard let source = sources[id] else { return }
        let next = refreshed(source, id: id)
        sources[id] = next
        if next.item != source.item { publish() }
    }

    private func look() {
        var changed = false
        for (id, source) in sources {
            let next = refreshed(source, id: id)
            if source.item != next.item || source.paused != next.paused { changed = true }
            sources[id] = next
        }
        if changed || sources.isEmpty { publish() }
        stopIfIdle()
    }

    private func stopIfIdle() {
        if sources.isEmpty {
            timer?.invalidate()
            timer = nil
        }
    }

    private func publish() {
        let next = enabled ? sources.sorted { $0.key < $1.key }.compactMap(\.value.item) : []
        if next != items { items = next }
        onTransfer?(sources.compactMapValues { source in
            guard let item = source.item, !source.paused,
                  item.total == 0 || item.done < item.total else { return nil }
            return item.done
        })
    }

    private func refreshed(_ old: Source, id: Int) -> Source {
        var source = old
        let progress = source.progress
        // macOS sends the name and the kind of another program's download only after this question.
        _ = progress.userInfo
        // Copying and unpacking are announced in the same way.
        guard progress.fileOperationKind == .downloading, let url = progress.fileURL else { return source }
        let target = Self.finalURL(url)
        if target != url { source.browserTarget = target }
        // Do not perform filesystem calls on the main thread or on every timer tick.
        if source.checked != url || now >= source.retryAt {
            if source.checked != url { source.retries = 0 }
            source.checked = url
            source.retryAt = .infinity
            source.origin = nil
            source.item = nil
            let queue = target != url ? browserMetadata : metadata
            queue.async { [weak self, inspect] in
                let origin = inspect(url)
                DispatchQueue.main.async { [weak self] in
                    guard let self, var current = self.sources[id], current.checked == url else { return }
                    // Hydration never becomes a browser transfer. Stop sampling
                    // this Progress without cancelling or changing the operation.
                    // Its subscriber's eventual end(id) is now a no-op.
                    if origin == .fetching {
                        self.sources[id] = nil
                        self.stopIfIdle()
                        if current.item != nil { self.publish() }
                        return
                    }
                    current.origin = origin
                    if origin == .missing, current.browserTarget != target {
                        // The advertised final name can be absent until well into a
                        // transfer. Back off but keep checking while it is published.
                        current.retries = min(5, current.retries + 1)
                        current.retryAt = self.now + Double(current.retries) * self.pace
                    }
                    self.sources[id] = current
                    self.refresh(id)
                }
            }
        }
        guard let origin = source.origin, origin.allows(url, fromBrowser: source.browserTarget == target) else { return source }
        if origin == .browser { source.browserTarget = target }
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
        if onTransfer != nil { source.paused = progress.isPaused || progress.isCancelled }
        source.seen = now
        return source
    }

    /// The browser has stopped announcing: the file is ready or the download was cancelled.
    func end(_ id: Int) {
        guard let source = sources.removeValue(forKey: id) else { return }
        stopIfIdle()
        if source.item != nil { publish() }
        let progress = source.progress
        _ = progress.userInfo
        let total = progress.totalUnitCount
        guard progress.fileOperationKind == .downloading, !progress.isCancelled, let url = progress.fileURL else { return }
        let target = Self.finalURL(url)
        let browser = target != url || source.browserTarget == target
        if browser {
            browserTargets = browserTargets.filter { now - $0.value < 10 * pace }
            browserTargets[target.path] = now
        }
        guard total > 0, progress.completedUnitCount >= total else { return }
        let generation = generation
        // Most browsers also report the final name. This is for the others.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2 * pace) { [weak self] in
            guard self?.generation == generation else { return }
            self?.arrived(target, size: total, fromBrowser: browser)
        }
    }

    func arrived(_ url: URL, size: Int64? = nil, fromBrowser: Bool = false) {
        guard enabled, url.isFileURL else { return }
        let generation = generation
        let seen = browserTargets[url.path].map { now - $0 < 10 * pace } ?? false
        let browser = fromBrowser || seen || sources.values.contains { $0.browserTarget == url }
        metadata.async { [weak self, inspect] in
            guard inspect(url).allows(url, fromBrowser: browser),
                  let values = try? url.resourceValues(forKeys: [.fileSizeKey]) else { return }
            let file = File(url: url, size: values.fileSize.map(Int64.init) ?? size)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.enabled, self.generation == generation else { return }
                self.recent = self.recent.filter { self.now - $0.value < 10 * self.pace }
                guard self.recent[url.path] == nil else { return }
                self.recent[url.path] = self.now
                self.finished(file)
            }
        }
    }

    /// Browsers add their own ending while a file is incomplete.
    nonisolated static func finalURL(_ url: URL) -> URL {
        ["crdownload", "download", "part", "partial", "opdownload"].contains(url.pathExtension.lowercased())
            ? url.deletingPathExtension() : url
    }

    /// Shows made-up downloads in pictures.
    func preview(_ items: [Item]) { self.items = items }
}
