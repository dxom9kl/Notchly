import AppKit
import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

private enum AudioSource: String {
    case spotify = "com.spotify.client"
    case music = "com.apple.Music"
}

private struct RemoteSong {
    var playing = false
    var title = ""
    var artist = ""
    var length = 0.0
    var elapsed = 0.0
    var cover: Data?
    var coverURL: URL?
    var videoID: String?
    var musicSite = false
    var identity: String { (videoID ?? "") + title + "\u{0}" + artist + "\u{0}" + String(length) }
}

private struct BrowserSnapshot {
    let revision = UUID()
    let born = Date()
    /// The browser didn't answer in time.
    var failed = false
    let allowed: Bool
    let denied: Bool
    var song: RemoteSong
    var probe: (() -> Bool?)?
    var tracked: YouTubeBridge.TrackedTab?
    var checked = Date()

    init(_ result: Result<YouTubeBridge.Reading, Error>, options: MediaOptions) {
        switch result {
        case .success(.hidden):
            allowed = false
            denied = false
            song = RemoteSong()
        case .success(.other):
            allowed = options.otherSites
            denied = false
            song = RemoteSong(playing: true)
        case .success(.video(let tab)):
            allowed = options.allows(site: tab.isMusic ? .music : .video)
            denied = false
            song = RemoteSong(playing: tab.playing ?? true, title: tab.title, artist: tab.artist,
                              length: tab.duration, elapsed: tab.elapsed, coverURL: tab.thumbnail,
                              videoID: tab.videoID, musicSite: tab.isMusic)
            probe = tab.probe
            tracked = tab.tracked
        case .failure(let error):
            allowed = options.allows(site: .unknown)
            denied = [-1743, -1744].contains((error as NSError).code)
            failed = true
            song = RemoteSong(playing: true)
        }
    }

    /// Whether this answer says less than the one before, because the browser or the page was busy.
    func isPoorer(than old: Self) -> Bool {
        guard !denied, old.song.videoID != nil, Date().timeIntervalSince(old.born) < 15 else { return false }
        return failed || song.videoID == old.song.videoID && probe == nil && old.probe != nil
    }
}

private enum PlayerCommand {
    case toggle, previous, next, seek(Double)
    var name: String {
        switch self {
        case .toggle: "toggle"
        case .previous: "previous"
        case .next: "next"
        case .seek: "seek"
        }
    }
    var number: Int32? {
        switch self {
        case .toggle: 2
        case .next: 4
        case .previous: 5
        case .seek: nil
        }
    }
    var seconds: Double { if case let .seek(t) = self { return t }; return 0 }
}

// Transport only. If the private command API isn't available on a newer
// system, fail cleanly. Metadata always comes from the source app itself.
private enum SystemTransport {
    typealias Send = @convention(c) (Int32, CFDictionary?) -> Bool
    private static let send: Send? = {
        guard let framework = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY),
              let symbol = dlsym(framework, "MRMediaRemoteSendCommand") else { return nil }
        return unsafeBitCast(symbol, to: Send.self)
    }()

    static func perform(_ command: PlayerCommand) -> Bool {
        guard let number = command.number, let send else { return false }
        return send(number, nil)
    }
}

// Music and Spotify publish the same four-character codes for playback properties
// in their scripting dictionaries. Address a running process, never launch it from a poll.
private struct AudioBridge {
    typealias Descriptor = NSAppleEventDescriptor
    let source: AudioSource
    let pid: pid_t

    private func code(_ key: String) -> OSType {
        key.utf8.reduce(OSType(0)) { ($0 << 8) | OSType($1) }
    }

    private func send(_ suite: String, _ id: String, object: Descriptor? = nil, value: Descriptor? = nil) throws -> Descriptor? {
        let event = Descriptor(eventClass: code(suite), eventID: code(id),
                               targetDescriptor: Descriptor(processIdentifier: pid),
                               returnID: -1, transactionID: 0)
        if let object { event.setParam(object, forKeyword: code("----")) }
        if let value { event.setParam(value, forKeyword: code("data")) }
        let reply = try event.sendEvent(options: [.waitForReply, .canInteract], timeout: 2)
        if let err = reply.paramDescriptor(forKeyword: code("errn"))?.int32Value, err != 0 {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(err))
        }
        return reply.paramDescriptor(forKeyword: code("----"))
    }

    private func spec(_ key: String, of container: Descriptor? = nil, first: Bool = false) -> Descriptor {
        let record = Descriptor.record()
        record.setDescriptor(Descriptor(typeCode: code(first ? key : "prop")), forKeyword: code("want"))
        record.setDescriptor(Descriptor(enumCode: code(first ? "indx" : "prop")), forKeyword: code("form"))
        record.setDescriptor(first ? Descriptor(int32: 1) : Descriptor(typeCode: code(key)), forKeyword: code("seld"))
        record.setDescriptor(container ?? .null(), forKeyword: code("from"))
        return record.coerce(toDescriptorType: code("obj ")) ?? record
    }

    private func read(_ key: String, of container: Descriptor? = nil) -> Descriptor? {
        try? send("core", "getd", object: spec(key, of: container))
    }

    func perform(_ command: PlayerCommand) throws {
        let suite = source == .spotify ? "spfy" : "hook"
        switch command {
        case .toggle: _ = try send(suite, "PlPs")
        case .next: _ = try send(suite, "Next")
        case .previous: _ = try send(suite, "Prev")
        case .seek(let value): _ = try send("core", "setd", object: spec("pPos"), value: Descriptor(double: value))
        }
    }

    func order(changing change: PlaybackOrder.Change?) throws -> PlaybackOrder {
        var order = PlaybackOrder(music:source == .music)
        if let change {
            let key: String, value: Descriptor
            switch change {
            case .shuffle(let on):
                key = order.shuffleKey
                value = Descriptor(boolean:on)
            case .loop(let mode):
                guard order.supported.contains(mode) else { return order }
                key = order.loopKey
                value = order.music ? Descriptor(enumCode:code(mode.rawValue)) : Descriptor(boolean:mode != .off)
            }
            _ = try send("core","setd",object:spec(key),value:value)
        }
        if let state = read(order.shuffleKey) { order.shuffle = state.booleanValue }
        if let state = read(order.loopKey) {
            if order.music {
                order.loop = order.supported.first { code($0.rawValue) == state.enumCodeValue }
            } else { order.loop = state.booleanValue ? .all : .off }
        }
        return order
    }

    func snapshot(previous: String?) throws -> RemoteSong {
        let state = try send("core", "getd", object: spec("pPlS"))
        var song = RemoteSong(playing: state?.enumCodeValue == code("kPSP"))
        let track = spec("pTrk")
        guard let title = read("pnam", of: track)?.stringValue, !title.isEmpty else { return song }
        song.title = title
        song.artist = read("pArt", of: track)?.stringValue ?? ""
        let length = read("pDur", of: track)?.doubleValue ?? 0
        if length.isFinite, length > 0 { song.length = length / (source == .spotify ? 1000 : 1) }
        let elapsed = read("pPos")?.doubleValue ?? 0
        if elapsed.isFinite { song.elapsed = max(0, elapsed) }
        if previous != song.identity {
            if source == .music {
                song.cover = read("pRaw", of: spec("cArt", of: track, first: true))?.data
            } else if let address = read("aUrl", of: track)?.stringValue, let url = URL(string: address), url.scheme == "https" {
                song.coverURL = url
            }
        }
        return song
    }
}

@MainActor
final class Player: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var isPlaying = false {
        didSet {
            guard oldValue != isPlaying else { return }
            pauseTask?.cancel()
            if isPlaying {
                base.stamp = Date()
                if pauseVisible { pauseVisible = false }
            } else if bundle != nil {
                let stopped = audio?.currentTime ?? base.time + max(0, -base.stamp.timeIntervalSinceNow)
                base = (length > 0 ? min(stopped, length) : stopped, Date())
                if length > 0 { elapsed = base.time }
                pauseVisible = true
                pauseTask = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(1250)) } catch { return }
                    self?.pauseVisible = false
                }
            }
        }
    }
    @Published private(set) var pauseVisible = false
    enum BrowserStatus { case normal, blocked, filtered, basic }
    @Published private(set) var browserStatus = BrowserStatus.normal
    var showsPlayback: Bool { isPlaying || pauseVisible }
    private var pauseTask: Task<Void, Never>?
    private var signalSource: PlaybackSignals?
    private var options = MediaOptions()
    private var lastClients: [AudioOutputs.Client] = []
    private var signalEpoch = 0
    private var monitoring = false
    private var scanAgain = false
    private var snapshots: [String: BrowserSnapshot] = [:]
    private var checks: [String: UUID] = [:]
    private var displayedSnapshot: UUID?
    private var probing: Task<Void, Never>?
    private var observedVideo: String?
    private var changingUntil = Date.distantPast
    @Published private(set) var title = ""
    @Published private(set) var artwork: NSImage?
    @Published fileprivate private(set) var artist = ""
    @Published fileprivate private(set) var length = 0.0
    @Published fileprivate private(set) var elapsed = 0.0
    @Published private var remoteLabel = ""
    fileprivate var sourceLabel: String {
        bundle == local ? tr("На Mac", "On this Mac") : remoteLabel
    }
    @Published fileprivate private(set) var sourceIcon: NSImage?
    fileprivate enum Notice {
        case commandUnavailable, playbackFailed

        var message: String {
            switch self {
            case .commandUnavailable: tr("Команда недоступна", "Control unavailable")
            case .playbackFailed: tr("Не вдалося відтворити", "Playback failed")
            }
        }
    }
    @Published fileprivate private(set) var notice: Notice?
    @Published fileprivate private(set) var denied = false
    @Published fileprivate private(set) var videoID: String?
    @Published fileprivate private(set) var bundle: String?
    private var queue: [URL] = []
    private var index = 0
    private var audio: AVAudioPlayer?
    private let localLoader: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "ua.obriy.local-track"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 1
        return queue
    }()
    private var loadingTrack: UUID?
    private var playWhenReady = false
    private var timer: Timer?
    private var metadataTask: Task<Void, Never>?
    private let events = DispatchQueue(label: "obriy.player", qos: .userInitiated)
    private let outputs = DispatchQueue(label: "obriy.outputs", qos: .utility)
    private var version = 0
    private var fetching = false
    private var scanning = false
    private var currentIdentity: String?
    private var lastPoll = Date.distantPast
    private var idleSince: Date?
    private var base = (time: 0.0, stamp: Date())
    private var choice = SourceSelection()
    /// The app that somebody picked, as long as it plays.
    private var chosen: String?
    /// All apps that play music now.
    @Published private(set) var playing: [String] = []
    private var sourceName = ""
    private var lastAudible = Set<String>()
    private var wasRunning: Bool = false
    private var nextQuery = Date.distantPast
    private var commandMessageUntil = Date.distantPast
    private let local = "ua.obriy.audio"
    var visible = false {
        didSet {
            guard visible != oldValue else { return }
            reschedule()
            if visible { refresh() }
        }
    }
    var savingPower = false {
        didSet { if savingPower != oldValue { reschedule() } }
    }
    var suspended = false {
        didSet {
            guard suspended != oldValue, monitoring else { return }
            if suspended {
                timer?.invalidate()
                timer = nil
                scanAgain = false
                endProbe()
                checks.removeAll()
                displayedSnapshot = nil
            } else {
                reschedule()
                refresh()
            }
        }
    }
    /// Once and for good: Core Audio never lets go of a listener that is a Swift closure, so a new set after every sleep would only add to the old ones.
    private func observeOutput() {
        signalSource = PlaybackSignals { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.suspended else { return }
                self.scan()
            }
        }
        reschedule()
    }
    private func reschedule() {
        guard monitoring else { return }
        let cadence = PlaybackCadence(visible:visible,selected:bundle != nil,playing:isPlaying,
                                      browser:!snapshots.isEmpty,saving:savingPower,suspended:suspended)
        guard timer?.timeInterval != cadence.interval else { return }
        timer?.invalidate()
        timer = nil
        guard let interval = cadence.interval else { return }
        let tick = Timer(timeInterval:interval,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scan() }
        }
        tick.tolerance = cadence.tolerance
        RunLoop.main.add(tick,forMode:.common)
        timer = tick
    }
    var picture: NSImage? { artwork ?? sourceIcon }
    var dockSource: String { sourceLabel }
    var dockLocal: Bool { bundle == local }
    var dockBadge: NSImage? { dockMusic.source && artwork != nil ? sourceIcon : nil }
    var dockClient: String? {
        guard !denied, let id = bundle, AudioSource(rawValue:id) != nil, !title.isEmpty else { return nil }
        return id
    }
    var dockFallback: String { artist.isEmpty ? (dockSource.isEmpty ? "Notchly" : dockSource) : artist }
    @Published private(set) var dockMusic = MediaOptions.Tile()
    @Published var dockShuffle = false
    @Published var dockRepeat = false
    /// Where the song is at this very moment, between two looks at the player.
    var position: Double {
        if let audio { return audio.currentTime }
        return base.time + (isPlaying ? max(0, -base.stamp.timeIntervalSinceNow) : 0)
    }
    /// Nil if only the name of an app is known.
    var song: Song? {
        title.isEmpty || bundle == nil ? nil : Song(title: title, artist: artist, length: length, isVideo: videoID != nil && remoteLabel == "YouTube")
    }

    override convenience init() { self.init(monitor: true) }

    init(monitor: Bool) {
        super.init()
        guard monitor else { return }
        monitoring = true
        observeOutput()
        for source in ["com.spotify.client.PlaybackStateChanged", "com.apple.Music.playerInfo"] {
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(playbackChanged(_:)),
                name: .init(source), object: nil, suspensionBehavior: .deliverImmediately)
        }
    }

    deinit {
        timer?.invalidate()
        signalSource?.stop()
        DistributedNotificationCenter.default().removeObserver(self)
        probing?.cancel()
        pauseTask?.cancel()
    }

    @objc private func playbackChanged(_ notification: Notification) {
        let id = notification.name.rawValue.hasPrefix("com.spotify") ? AudioSource.spotify.rawValue : AudioSource.music.rawValue
        guard !suspended, options.allows(id) else { return }
        if id == bundle, let state = (notification.userInfo?["Player State"] as? String)?.lowercased() {
            if state == "paused" || state == "stopped" {
                changingUntil = Date(timeIntervalSinceNow: 0.32)
                if isPlaying { isPlaying = false }
            } else if state == "playing" {
                changingUntil = .distantPast
                if !isPlaying { isPlaying = true }
            }
        }
        refresh()
    }

    /// Apply immediately, including the current track and the alternate-source menu.
    func configure(_ next: MediaOptions) {
        if dockMusic != next.dock { dockMusic = next.dock }
        guard !options.sameSources(as: next) else { options = next; return }
        let sitesChanged = options.playersOnly != next.playersOnly || options.youtube != next.youtube || options.youtubeMusic != next.youtubeMusic || options.otherSites != next.otherSites
        options = next
        snapshots = snapshots.filter { !sitesChanged && next.allows($0.key) }
        checks.removeAll()
        if let id = bundle, id != local {
            let browser = SourceSelection.browsers.contains(id)
            let owner = app(id)
            if (sitesChanged && browser) || !next.includes(id,browser:browser,name:owner?.localizedName,path:owner?.bundleURL?.path) {
                clear()
            }
        }
        detect(lastClients)
        refresh()
    }

    private func scan() {
        guard signalSource != nil else { return }
        if visible && isPlaying && length > 0 {
            let time = audio?.currentTime ?? (base.time + max(0, -base.stamp.timeIntervalSinceNow))
            elapsed = min(length, time)
        }
        guard !scanning else { scanAgain = true; return }
        scanning = true
        let epoch = signalEpoch
        outputs.async { [weak self] in
            let clients = AudioOutputs.clients(onlyRunning:true)
            DispatchQueue.main.async {
                guard let self else { return }
                self.scanning = false
                if !self.suspended && self.signalEpoch == epoch { self.detect(clients) }
                if self.scanAgain { self.scanAgain = false; self.scan() }
            }
        }
    }

    func refresh() {
        lastPoll = .distantPast
        scan()
    }

    private func app(_ id: String) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { !$0.isTerminated })
    }

    private func detect(_ clients: [AudioOutputs.Client]) {
        guard !suspended else { return }
        defer { reschedule() }
        lastClients = clients
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let enabled = SourceSelection.music(clients, watching: videoID == nil ? nil : bundle).filter {
            guard options.allows($0), let owner = app($0), owner.activationPolicy == .regular else { return false }
            return options.includes($0,browser:SourceSelection.browsers.contains($0),name:owner.localizedName,path:owner.bundleURL?.path)
        }
        let browsers = options.hasSite ? enabled.intersection(SourceSelection.browsers) : []
        // Reclassify a browser after silence. Never reuse another tab's prior approval.
        for id in SourceSelection.browsers where !browsers.contains(id) {
            snapshots[id] = nil
            checks[id] = nil
        }
        for id in browsers where options.filtersSites || bundle == id {
            readBrowser(id)
        }
        let status: BrowserStatus
        if browsers.contains(where: { snapshots[$0]?.denied == true }) {
            status = .blocked
        } else if browsers.contains(where: { snapshots[$0]?.song.videoID != nil && snapshots[$0]?.probe == nil }) {
            status = .basic
        } else if browsers.contains(where: { snapshots[$0]?.allowed == false }) ||
                    (!options.hasSite && !enabled.isDisjoint(with: SourceSelection.browsers)) {
            status = .filtered
        } else {
            status = .normal
        }
        if browserStatus != status { browserStatus = status }
        let live = enabled.filter { id in
            !SourceSelection.browsers.contains(id) ||
            (browsers.contains(id) && (snapshots[id]?.allowed ?? !options.filtersSites))
        }
        if let id = bundle, snapshots[id]?.allowed == false { clear() }
        let fresh = live.subtracting(lastAudible)
        lastAudible = live
        let list = live.union(bundle.map { $0 == local ? [] : [$0] } ?? []).sorted()
        if list != playing { playing = list }
        if let chosen, !live.contains(chosen) { self.chosen = nil }
        let automatic = choice.choose(active: live.filter { snapshots[$0]?.song.playing != false },
                                      front: front, current: bundle)
        let candidate = chosen ?? automatic
        if bundle == local {
            if (loadingTrack != nil || audio?.isPlaying == true) && fresh.intersection(SourceSelection.supported).isEmpty { return }
            if candidate == nil { return }
        }

        if let candidate, candidate != bundle { take(candidate) }
        guard let id = bundle, id != local else { return }
        guard let running = app(id) else { clear(); return }
        let audible = live.contains(id)
        if audible { idleSince = nil }
        else if idleSince == nil { idleSince = Date() }
        let idle = -(idleSince ?? Date()).timeIntervalSinceNow
        // Never keep a stale thumbnail for a closed tab indefinitely.
        let native = AudioSource(rawValue:id) != nil
        if !options.keepIdle(idle, player:native, browser:SourceSelection.browsers.contains(id)) {
            clear(); return
        }
        if commandMessageUntil < Date(), notice != nil { notice = nil }
        let changing = Date() < changingUntil
        if !audible && isPlaying && !changing { isPlaying = false }
        if SourceSelection.browsers.contains(id) {
            guard audible else {
                endProbe()
                displayedSnapshot = nil
                return
            }
            readBrowser(id)
            if !changing, !fetching, let snapshot = snapshots[id], snapshot.revision != displayedSnapshot {
                displayedSnapshot = snapshot.revision
                apply(snapshot.song, audible: true)
                if snapshot.denied { denied = true }
                startProbe(id, snapshot: snapshot)
            }
            return
        }
        if !SourceSelection.supported.contains(id) {
            if !changing && isPlaying != audible { isPlaying = audible }
            return
        }
        let changed = wasRunning != audible
        wasRunning = audible
        let period = audible ? (visible ? 1.15 : 2.3) : (visible ? 3.0 : 14.0)
        if audible && (changed || denied) && !isPlaying && !changing { isPlaying = true }
        guard !fetching, Date() >= nextQuery,
              changed || -lastPoll.timeIntervalSinceNow >= period else { return }
        if !audible && !visible && idle > 5 { return }
        fetch(id: id,pid: running.processIdentifier)
    }

    private func take(_ id: String) {
        guard let running = app(id) else { return }
        clear()
        bundle = id
        sourceName = running.localizedName ?? id
        remoteLabel = sourceName
        sourceIcon = running.icon
        isPlaying = snapshots[id]?.song.playing ?? true
    }

    /// Shows another app that plays at the same time.
    func choose(_ id: String) {
        guard id != bundle, playing.contains(id), options.allows(id) else { return }
        chosen = id
        take(id)
        refresh()
    }
    func face(of id: String) -> (name: String, icon: NSImage?) { app(id).map { ($0.localizedName ?? id, $0.icon) } ?? (id, nil) }
    func isShown(_ id: String) -> Bool { id == bundle }

    /// One full browser scan at a time, never one per animation frame or volume tick.
    private func readBrowser(_ id: String) {
        guard checks[id] == nil else { return }
        if let last = snapshots[id] {
            let interval = last.denied ? 20.0 : visible ? 1.0 : 2.1
            guard -last.checked.timeIntervalSinceNow >= interval else { return }
        }
        let token = UUID(), options = options
        checks[id] = token
        let video = snapshots[id]?.song.videoID ?? (bundle == id ? videoID : nil)
        let tracked = snapshots[id].flatMap { $0.song.playing && $0.checked != .distantPast ? $0.tracked : nil }
        events.async { [weak self] in
            let reading = Result { try YouTubeBridge.read(browserID: id, previousID: video, options: options, tracked: tracked) }
            let snapshot = BrowserSnapshot(reading, options: options)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.checks[id] == token else { return }
                self.checks[id] = nil
                if !options.filtersSites, let old = self.snapshots[id], snapshot.isPoorer(than: old) {
                    self.snapshots[id]?.checked = Date()
                } else {
                    self.snapshots[id] = snapshot
                }
                self.detect(self.lastClients)
            }
        }
    }

    private func endProbe() {
        probing?.cancel()
        probing = nil
        observedVideo = nil
    }

    /// Only the already identified, script-enabled video needs this check. Browsers
    /// can keep an audio device running for seconds after the user pauses the video.
    private func startProbe(_ id: String, snapshot: BrowserSnapshot) {
        guard snapshot.probe != nil, let video = snapshot.song.videoID else { endProbe(); return }
        guard observedVideo != video else { return }
        endProbe()
        observedVideo = video
        probing = Task { [weak self] in
            while !Task.isCancelled {
                let pace = self?.visible == true ? 220 : 900
                do { try await Task.sleep(for: .milliseconds(pace), tolerance: .milliseconds(pace / 9)) } catch { return }
                guard let self, self.bundle == id, self.observedVideo == video,
                      let current = self.snapshots[id], let probe = current.probe else { return }
                if self.fetching || Date() < self.changingUntil { continue }
                let playing: Bool? = await withCheckedContinuation { continuation in
                    self.events.async { continuation.resume(returning: probe()) }
                }
                guard !Task.isCancelled, self.snapshots[id]?.revision == current.revision,
                      !self.fetching, Date() >= self.changingUntil else { continue }
                guard let playing else {
                    self.endProbe()
                    self.snapshots[id]?.checked = .distantPast
                    self.readBrowser(id)
                    return
                }
                if self.isPlaying != playing {
                    self.snapshots[id]?.song.playing = playing
                    self.isPlaying = playing
                }
            }
        }
    }

    private func fetch(id: String, pid: pid_t) {
        let token = version
        let previous = currentIdentity
        guard let source = AudioSource(rawValue: id) else { return }
        fetching = true
        lastPoll = Date()
        events.async { [weak self] in
            let result = Result<RemoteSong, Error> {
                try AudioBridge(source: source,pid:pid).snapshot(previous:previous)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.version == token, self.bundle == id else { return }
                self.fetching = false
                guard Date() >= self.changingUntil else { self.lastPoll = .distantPast; return }
                switch result {
                case let .success(song):
                    self.apply(song, audible:self.lastAudible.contains(id))
                case let .failure(error):
                    let code = (error as NSError).code
                    self.denied = [-1743,-1744].contains(code)
                    if self.denied { self.nextQuery = Date(timeIntervalSinceNow:20) }
                    self.isPlaying = self.lastAudible.contains(id)
                }
            }
        }
    }

    private func apply(_ song: RemoteSong, audible: Bool) {
        if denied { denied = false }
        let playing = song.playing && audible
        if isPlaying != playing { isPlaying = playing }
        let position = song.elapsed.isFinite ? max(0,song.elapsed) : 0
        base = (position, Date())
        if elapsed != position { elapsed = position }
        let label = song.videoID != nil ? (song.musicSite ? "YouTube Music" : "YouTube") : sourceName
        if label != remoteLabel { remoteLabel = label }
        guard currentIdentity != song.identity else { return }
        currentIdentity = song.identity
        title = song.title
        artist = song.artist
        videoID = song.videoID
        length = song.length.isFinite ? max(0,song.length) : 0
        metadataTask?.cancel()
        artwork = song.cover.flatMap(NSImage.init(data:))
        if let url = song.coverURL, url.scheme == "https" {
            let track = song.identity
            metadataTask = Task { [weak self] in
                var req = URLRequest(url:url, timeoutInterval:8)
                req.httpShouldHandleCookies = false
                guard let (data,reply) = try? await URLSession.shared.data(for:req),
                      (reply as? HTTPURLResponse)?.statusCode == 200,
                      !Task.isCancelled, self?.currentIdentity == track,
                      data.count < 12_000_000, let image = NSImage(data:data) else { return }
                self?.artwork = image
            }
        }
    }

    func toggle() {
        if loadingTrack != nil { playWhenReady.toggle(); return }
        if let audio {
            if audio.isPlaying { audio.pause() } else { audio.play() }
            isPlaying = audio.isPlaying
        } else { send(.toggle) }
    }
    func previous() { if bundle == local { playFile(index-1) } else { send(.previous) } }
    func next() {
        if bundle == local {
            let step = dockShuffle && queue.count > 1 ? Int.random(in:1..<queue.count):1
            playFile(index+step)
        } else { send(.next) }
    }
    fileprivate func seek(_ fraction: Double) {
        guard fraction.isFinite, length > 0 else { return }
        elapsed = length * min(1,max(0,fraction))
        base = (elapsed, Date())
        if let audio { audio.currentTime = elapsed } else { send(.seek(elapsed)) }
    }

    func jump(to seconds: Double) {
        guard length > 0 else { return }
        seek(seconds / length)
    }

    /// Called only for a visible music card. Replies from an old client cannot
    /// update the controls of the app that replaced it.
    func readOrder(for id: String, changing change: PlaybackOrder.Change? = nil) async -> PlaybackOrder? {
        guard dockClient == id, let source = AudioSource(rawValue:id),
              let pid = app(id)?.processIdentifier, !Task.isCancelled else { return nil }
        let value: PlaybackOrder? = await withCheckedContinuation { reply in
            events.async {
                guard NSRunningApplication(processIdentifier:pid)?.bundleIdentifier == id else {
                    reply.resume(returning:nil)
                    return
                }
                reply.resume(returning:try? AudioBridge(source:source,pid:pid).order(changing:change))
            }
        }
        guard !Task.isCancelled, dockClient == id, app(id)?.processIdentifier == pid else { return nil }
        return value
    }

    #if NOTCHLY_TEST_FIXTURES
    func dockFixture(_ track: Song?, current:Double = 0, playing:Bool = false, picture:NSImage? = nil) {
        clear()
        guard let track else { return }
        bundle = "test.notchly.fixture"
        sourceName = "Notchly"
        apply(RemoteSong(playing:playing,title:track.title,artist:track.artist,length:track.length,elapsed:current),audible:playing)
        artwork = picture
        sourceIcon = NSImage(systemSymbolName:"music.note.list",accessibilityDescription:nil)
    }
    #endif

    enum DockAction { case toggle,previous,next }

    func controls(_ app:NSRunningApplication) -> Bool {
        guard let id = app.bundleIdentifier,!app.isTerminated else { return false }
        return AudioSource(rawValue:id) != nil && options.allows(id)
    }

    /// A menu opened on Music must never accidentally control a browser,
    /// Spotify or the last global Now Playing source.
    func direct(_ action:DockAction,to app:NSRunningApplication,failed:@escaping ()->Void) {
        guard controls(app),let id = app.bundleIdentifier,let source = AudioSource(rawValue:id) else { return failed() }
        let pid = app.processIdentifier
        let command:PlayerCommand
        switch action {
        case .previous:command = .previous
        case .toggle:command = .toggle
        case .next:command = .next
        }
        events.async { [weak self] in
            do {
                guard NSRunningApplication(processIdentifier:pid)?.bundleIdentifier == id else {
                    DispatchQueue.main.async { failed() }
                    return
                }
                try AudioBridge(source:source,pid:pid).perform(command)
                DispatchQueue.main.asyncAfter(deadline:.now()+0.1) { self?.refresh() }
            } catch { DispatchQueue.main.async { failed() } }
        }
    }

    private func send(_ command: PlayerCommand) {
        let id = bundle ?? ""
        guard !id.isEmpty || (options.allApps && options.exceptions.isEmpty && !options.filtersSites) else { return }
        let pid = app(id)?.processIdentifier
        let video = videoID
        let music = remoteLabel == "YouTube Music"
        let restricted = denied
        let before = isPlaying
        // Without scripts nobody can tell whether a page has paused, so its sound decides.
        if case .toggle = command, bundle != nil, !SourceSelection.browsers.contains(id) || snapshots[id]?.probe != nil {
            changingUntil = Date(timeIntervalSinceNow: 0.32)
            isPlaying.toggle()
        }
        version += 1
        // An answer that is still on its way tells the state from before.
        checks[id] = nil
        let token = version
        fetching = true
        events.async { [weak self] in
            var handled = false
            if !restricted, let source = AudioSource(rawValue:id), let pid {
                do { try AudioBridge(source:source,pid:pid).perform(command); handled = true }
                catch { handled = false }
            } else if let video, !restricted {
                handled = YouTubeBridge.control(browserID:id, videoID:video, music:music, command:command.name, seconds:command.seconds)
            }
            if !handled { handled = SystemTransport.perform(command) }
            let success = handled
            DispatchQueue.main.asyncAfter(deadline:.now()+0.12) { [weak self] in
                guard let self, self.version == token else { return }
                self.fetching = false
                self.checks[id] = nil
                self.snapshots[id]?.checked = .distantPast
                if !success {
                    self.changingUntil = .distantPast
                    if case .toggle = command, self.isPlaying != before { self.isPlaying = before }
                    self.notice = .commandUnavailable
                    self.commandMessageUntil = Date(timeIntervalSinceNow:3)
                }
                self.refresh()
            }
        }
    }

    private func clear() {
        endProbe()
        displayedSnapshot = nil
        changingUntil = .distantPast
        pauseTask?.cancel()
        if pauseVisible { pauseVisible = false }
        audio?.stop()
        audio = nil
        localLoader.cancelAllOperations()
        loadingTrack = nil
        playWhenReady = false
        queue = []
        metadataTask?.cancel()
        version += 1
        fetching = false
        bundle = nil
        title = ""
        artist = ""
        artwork = nil
        sourceIcon = nil
        videoID = nil
        currentIdentity = nil
        sourceName = ""
        remoteLabel = ""
        length = 0
        elapsed = 0
        base = (0, Date())
        notice = nil
        denied = false
        isPlaying = false
        wasRunning = false
        idleSince = nil
        lastPoll = .distantPast
        nextQuery = .distantPast
    }

    func permissions() {
        nextQuery = .distantPast
        if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    func pickLocal() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = true
        panel.prompt = tr("Відтворити", "Play")
        NotificationCenter.default.post(name: Notification.Name("NotchlyHold"), object: true)
        panel.begin { [weak self] result in
            defer { NotificationCenter.default.post(name: Notification.Name("NotchlyHold"), object: false) }
            if result == .OK { self?.openLocal(panel.urls) }
        }
    }

    func openLocal(_ files: [URL]) {
        let available = files.filter { $0.isFileURL && UTType(filenameExtension:$0.pathExtension)?.conforms(to:.audio) == true }
        guard !available.isEmpty else { return }
        clear()
        bundle = local
        queue = available
        playFile(0)
    }
    private func playFile(_ item: Int) {
        guard !queue.isEmpty else { return }
        index = (item + queue.count) % queue.count
        let url = queue[index]
        audio?.stop()
        audio = nil
        metadataTask?.cancel()
        isPlaying = false
        artist = ""
        artwork = nil
        elapsed = 0
        length = 0
        title = url.deletingPathExtension().lastPathComponent
        let ticket = UUID()
        loadingTrack = ticket
        playWhenReady = true
        localLoader.cancelAllOperations()
        localLoader.addOperation { [weak self] in
            let player = try? AVAudioPlayer(contentsOf:url)
            let prepared = player?.prepareToPlay() == true ? player : nil
            DispatchQueue.main.async { [weak self] in
                guard let self, self.loadingTrack == ticket, self.bundle == self.local else { return }
                self.loadingTrack = nil
                self.startPrepared(prepared,url:url)
            }
        }
    }

    // A slow file must never start playing after pause, Next or a source switch.
    private func startPrepared(_ prepared:AVAudioPlayer?,url:URL) {
        guard let track = prepared, !playWhenReady || track.play() else {
            notice = .playbackFailed
            commandMessageUntil = Date(timeIntervalSinceNow:4)
            return
        }
        notice = nil
        audio = track
        track.delegate = self
        length = track.duration
        isPlaying = playWhenReady
        metadataTask = Task { [weak self] in
            guard let items = try? await AVURLAsset(url: url).load(.commonMetadata) else { return }
            for item in items {
                if item.commonKey == .commonKeyArtwork, let value = try? await item.load(.dataValue), !Task.isCancelled {
                    self?.artwork = NSImage(data: value)
                } else if let value = try? await item.load(.stringValue), !Task.isCancelled {
                    if item.commonKey == .commonKeyTitle, !value.isEmpty { self?.title = value }
                    if item.commonKey == .commonKeyArtist { self?.artist = value }
                }
            }
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.audio === player else { return }
            if self.dockRepeat { self.playFile(self.index) }
            else if self.index + 1 < self.queue.count || self.dockShuffle && self.queue.count > 1 { self.next() }
            else {
                self.isPlaying = false
                self.audio?.currentTime = 0
                self.elapsed = 0
            }
        }
    }


}
private let playerPurple = Color(red: 0.73, green: 0.64, blue: 1)

private struct PlayerCover: View {
    let image: NSImage?
    let size: CGFloat

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).filling()
            } else {
                let dusk = [Color(red: 0.53, green: 0.35, blue: 1), Color(red: 0.98, green: 0.55, blue: 0.71), Color(red: 1, green: 0.80, blue: 0.56)]
                LinearGradient(colors: dusk, startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(nsImage: Hamster.record).resizable().interpolation(.high).scaledToFit()
                    .frame(width: size*0.90, height: size*0.90)
                    .shadow(color: .black.opacity(0.36), radius: size*0.04, y: size*0.035)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size*0.19, style: .continuous))
    }
}

private struct PlayerSlider: View {
    @ObservedObject var player: Player
    var timed: Bool
    var small = false
    @State private var value: Double?

    private func time(_ seconds: Double) -> String {
        let n = Int(min(604800, max(0, seconds)))
        return String(format: "%d:%02d", n / 60, n % 60)
    }

    var body: some View {
        HStack(spacing: small ? 6 : 10) {
            if timed { Text(time(value.map { $0 * player.length } ?? player.elapsed)) }
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let fraction = value ?? (player.length > 0 ? min(1, max(0, player.elapsed / player.length)) : 0)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.16))
                    Capsule().fill(playerPurple).frame(width: fraction*width)
                }
                .frame(height: value == nil ? 4 : 7)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value = min(1, max(0, $0.location.x / width)) }
                    .onEnded { event in
                        player.seek(event.location.x / width)
                        value = nil
                    })
                .allowsHitTesting(player.length > 0)
                .accessibilityLabel(tr("Позиція відтворення", "Playback position"))
                .accessibilityValue(time(fraction * player.length))
                .accessibilityAdjustableAction { direction in
                    player.seek(fraction + (direction == .increment ? 0.05 : -0.05))
                }
            }
            if timed { Text(time(player.length)) }
        }.frame(height: small ? 13 : 16)
        .font(.system(size: small ? 9.5 : 11, weight: .medium)).monospacedDigit()
        .foregroundStyle(.white.opacity(0.82))
        .keySpot("music.time", round: 7, turn: { player.jump(to: max(0, player.position + Double($0) * 5)) }, act: player.toggle)
    }
}

private struct PlayerControls: View {
    @ObservedObject var player: Player
    var large: Bool

    var body: some View {
        HStack(spacing: large ? 14 : 2) {
            transport("backward.fill", tr("Попередній трек", "Previous track"), player.previous)
            transport(player.isPlaying ? "pause.fill" : "play.fill",
                      player.isPlaying ? tr("Пауза", "Pause") : tr("Відтворити", "Play"), player.toggle, primary: true)
            transport("forward.fill", tr("Наступний трек", "Next track"), player.next)
        }
    }

    private func transport(_ symbol: String, _ label: String, _ action: @escaping () -> Void,
                           primary: Bool = false) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: (large ? 16 : 12) + (primary ? 3 : 0), weight: .semibold))
                .foregroundStyle(.white.opacity(primary ? 1 : 0.85))
                .frame(width: large ? 39 : 27, height: large ? 30 : 24)
        }.buttonStyle(SoftAction()).help(label).accessibilityLabel(label).keySpot("music." + (primary ? "play" : symbol), first: primary, act: action)
    }
}

private struct OriginLabel: View {
    @ObservedObject var player: Player
    var body: some View {
        HStack(spacing:4) {
            if player.videoID != nil {
                Image(systemName:"play.rectangle.fill").foregroundStyle(Color(red:1,green:0.36,blue:0.42))
            } else if let icon = player.sourceIcon {
                Image(nsImage:icon).resizable().frame(width:14,height:14)
            } else {
                Image(systemName:"waveform").foregroundStyle(playerPurple)
            }
            Text(player.sourceLabel).font(.system(size:10.5,weight:.medium))
                .foregroundStyle(.white.opacity(0.74)).lineLimit(1)
        }
    }
}

/// The way to the words of a song: a small letter beside its name.
private struct LyricsBadge: View {
    let on: Bool
    let action: () -> Void

    var body: some View {
        let title = on ? tr("Сховати текст", "Hide lyrics") : tr("Текст пісні", "Lyrics")
        Button(action: action) {
            Text(verbatim: "L").font(.system(size: 10.5, weight: .heavy)).foregroundStyle(.black).frame(width: 17, height: 17)
                .background(on ? playerPurple : .white.opacity(0.88), in: .rect(cornerRadius: 4.5)).padding(7).contentShape(Rectangle())
        }.buttonStyle(SoftAction()).padding(-7).help(title).accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
            .keySpot("music.lyrics", round: 5, act: action)
    }
}

private struct SongName: View {
    @ObservedObject var player: Player
    var full: Bool
    var badge: LyricsBadge?
    var body: some View {
        VStack(alignment:.leading,spacing:3) {
            HStack(spacing: 8) {
                name
                if player.song != nil { badge }
            }
            if player.bundle != nil && !player.isPlaying && player.notice == nil {
                Label(tr("Пауза", "Paused"), systemImage: "pause.fill").foregroundStyle(.white.opacity(0.76))
            } else if player.denied {
                Button(tr("Дати доступ ↗", "Allow access ↗")) { player.permissions() }
                    .buttonStyle(.plain).foregroundStyle(playerPurple).keySpot("music.access", round: 6) { player.permissions() }
            } else if let notice = player.notice {
                Text(notice.message).foregroundStyle(.orange)
            } else if player.bundle == nil {
                Text(full ? tr("Увімкни музику в обраній програмі", "Play music in an enabled app") : tr("Увімкни трек на Mac", "Play music on your Mac"))
                    .foregroundStyle(.white.opacity(0.68))
            } else {
                HStack(spacing:6) {
                    if !player.artist.isEmpty {
                        Text(player.artist).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                        if full { Text("·").foregroundStyle(.white.opacity(0.45)) }
                    }
                    if !player.title.isEmpty && (full || player.artist.isEmpty) {
                        OriginLabel(player:player).layoutPriority(1)
                    } else if player.artist.isEmpty {
                        Text(tr("Відтворюється", "Playing")).foregroundStyle(.white.opacity(0.6))
                    }
                }
            }
        }
        .lineLimit(1).font(.system(size:full ? 12 : 11)).frame(maxWidth:.infinity,alignment:.leading)
    }

    private var name: some View {
        Text(player.title.isEmpty ? (player.bundle == nil ? tr("Музика", "Music") : player.sourceLabel) : player.title)
            .font(.system(size: full ? 17 : 13.5, weight: .semibold)).lineLimit(full && player.length == 0 ? 2 : 1)
            .help(player.title)
    }
}

struct PlayerCard: View {
    @ObservedObject var player: Player
    var open: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: open) {
                PlayerCover(image: player.picture, size: 86)
                    .overlay(alignment: .bottomTrailing) {
                        if player.videoID != nil {
                            Image(systemName: "play.rectangle.fill")
                                .font(.system(size: 17)).symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .red)
                                .frame(width: 23, height: 23)
                                .background(.black, in: .rect(cornerRadius: 7))
                                .offset(x: 3, y: 2)
                        } else if let icon = player.sourceIcon, player.artwork != nil {
                            Image(nsImage: icon).resizable().frame(width: 25, height: 25)
                                .offset(x: 4, y: 3)
                        }
                    }
            }.buttonStyle(SoftAction()).help(tr("Відкрити плеєр", "Open player"))
                .accessibilityLabel(SectionID.music.title).keySpot("home.cover", round: 16, act: open)
            VStack(alignment: .leading, spacing: 0) {
                SongName(player: player, full: false)
                Spacer(minLength: 2)
                PlayerControls(player: player, large: false).padding(.leading, -5)
                if player.length > 0 {
                    Spacer(minLength: 2)
                    PlayerSlider(player: player, timed: true, small: true)
                }
            }.frame(height: player.length > 0 ? 84 : 66)
        }.frame(height: 86)
    }
}

/// The player and what belongs to it: the lyrics beside it or alone, or the devices for the sound below.
struct PlayerPage: View {
    @ObservedObject var player: Player
    @ObservedObject var hub: Hub
    @Namespace private var space

    private var readsLyrics: Bool { hub.music == .lyrics || hub.music == .words }
    private var still: Bool { !hub.options.behavior.animations }

    var body: some View {
        Group {
            switch hub.music {
            case .player, .outputs:
                VStack(spacing: 0) {
                    alone.frame(height: SectionID.music.contentHeight)
                    if hub.music == .outputs {
                        line(.horizontal).frame(height: 1).padding(.vertical, 6)
                        OutputsList(sound: hub.sound, player: player, keys: hub.keys).transition(.opacity.combined(with: .offset(y: -14)))
                    }
                }.frame(maxHeight: .infinity, alignment: .top)
            case .lyrics: beside
            case .words: words(large: true).transition(.opacity)
            }
        }
        .onAppear { hub.words.follow(readsLyrics ? player.song : nil) }
        .onChange(of: readsLyrics) { _, reads in hub.words.follow(reads ? player.song : nil) }
        .onChange(of: player.song) { _, song in if readsLyrics { hub.words.follow(song) } }
    }

    private var alone: some View {
        HStack(spacing: 18) {
            PlayerCover(image: player.picture, size: 108).matchedGeometryEffect(id: "cover", in: space)
            VStack(alignment: .leading, spacing: 0) {
                SongName(player: player, full: true, badge: badge)
                Spacer(minLength: 3)
                if player.length > 0 {
                    PlayerSlider(player: player, timed: true)
                    Spacer(minLength: 3)
                }
                PlayerControls(player: player, large: true).frame(maxWidth: .infinity).overlay(alignment: .trailing) { outputs }
            }.frame(height: player.length > 0 ? 101 : 87)
        }.padding(.trailing, 7)
    }

    private var beside: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    PlayerCover(image: player.picture, size: 74).matchedGeometryEffect(id: "cover", in: space)
                    SongName(player: player, full: false, badge: badge)
                }
                Spacer(minLength: 6)
                if player.length > 0 {
                    PlayerSlider(player: player, timed: true)
                    Spacer(minLength: 6)
                }
                HStack(spacing: 0) {
                    PlayerControls(player: player, large: true)
                    Spacer(minLength: 0)
                    outputs
                }
            }.padding(.vertical, 8).frame(width: 204)
            line(.vertical).frame(width: 1)
            words(large: false).transition(.opacity.combined(with: .offset(x: 24)))
        }
    }

    private func words(large: Bool) -> some View {
        LyricsColumn(words: hub.words, player: player, still: still, large: large)
            .overlay(alignment: .topTrailing) {
                let title = large ? tr("Показати плеєр", "Show the player") : tr("Текст на всю панель", "Lyrics on the whole panel")
                let turn = { hub.show(large ? .lyrics : .words) }
                Button(action: turn) {
                    Image(systemName: large ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right").font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9)).frame(width: 24, height: 24).tile(in: Circle()).padding(4).contentShape(Rectangle())
                }.buttonStyle(SoftAction()).help(title).accessibilityLabel(title).keySpot("music.whole", first: large, round: 16, act: turn)
                    // Beside the camera nothing is in its way.
                    .offset(x: 6, y: -14)
            }
    }

    private var badge: LyricsBadge { LyricsBadge(on: readsLyrics) { hub.show(readsLyrics ? .player : .lyrics) } }

    /// Its picture tells which device plays.
    private var outputs: some View {
        let on = hub.music == .outputs, title = tr("Куди йде звук", "Sound output")
        let turn = { hub.show(on ? .player : .outputs) }
        return Button(action: turn) {
            Image(systemName: hub.sound.symbol).font(.system(size: 14, weight: .semibold)).contentTransition(.symbolEffect(.replace))
                .foregroundStyle(on ? .black : .white).frame(width: 36, height: 28)
                .background { if on { Capsule().fill(playerPurple) } }
                .tile(in: Capsule())
        }.buttonStyle(SoftAction()).help(title).accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : []).keySpot("music.outputs", round: 14, act: turn)
    }

    private func line(_ axis: Axis) -> some View {
        LinearGradient(colors: [.white.opacity(0.05), .white.opacity(0.2), .white.opacity(0.05)], startPoint: axis == .vertical ? .top : .leading, endPoint: axis == .vertical ? .bottom : .trailing)
    }
}

/// Where the sound goes. If several apps play, a second column says whose music the player shows.
private struct OutputsList: View {
    @ObservedObject var sound: SoundOutputs
    @ObservedObject var player: Player
    let keys: KeyPilot

    var body: some View {
        KeyScroll(keys: keys, grid: KeyGrid(ids: sound.devices.map { "output:\($0.id)" })) {
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 0) {
                    ForEach(sound.devices) { device in
                        row("output:\(device.id)", device.name, on: device.id == sound.current, action: { sound.select(device) }) { selected in
                            Image(systemName: device.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(selected ? .black : .white)
                                .frame(width: 28, height: 28)
                                .background { if selected { RoundedRectangle(cornerRadius: 8).fill(playerPurple) } }
                                .tile(in: .rect(cornerRadius: 8))
                        }
                    }
                }.frame(maxWidth: .infinity)
                if player.playing.count > 1 {
                    VStack(spacing: 0) {
                        ForEach(player.playing, id: \.self) { id in
                            let face = player.face(of: id)
                            row("player:" + id, face.name, on: player.isShown(id), action: { player.choose(id) }) { _ in
                                if let icon = face.icon { Image(nsImage: icon).resizable().interpolation(.high).frame(width: 28, height: 28) }
                                else { Image(systemName: "waveform").frame(width: 28, height: 28) }
                            }
                        }
                    }.frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func row(_ id: String, _ name: String, on: Bool, action: @escaping () -> Void, @ViewBuilder picture: @escaping (Bool) -> some View) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                picture(on)
                Text(name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if on { Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(playerPurple) }
            }.padding(.horizontal, 4).frame(height: MusicView.row).contentShape(Rectangle())
        }.buttonStyle(SoftAction()).accessibilityAddTraits(on ? .isSelected : []).keySpot(id, act: action).id(id)
    }
}
