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
        // After a pause the time goes on from where it stood.
        didSet { if isPlaying, !oldValue { base.stamp = Date() } }
    }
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
    var visible = false { didSet { if visible { refresh() } } }
    var picture: NSImage? { artwork ?? sourceIcon }
    /// Where the song is at this very moment, between two looks at the player.
    var position: Double {
        if let audio { return audio.currentTime }
        return base.time + (isPlaying ? max(0, -base.stamp.timeIntervalSinceNow) : 0)
    }
    /// Nil if only the name of an app is known.
    var song: Song? {
        title.isEmpty || bundle == nil ? nil : Song(title: title, artist: artist, length: length, isVideo: videoID != nil && remoteLabel == "YouTube")
    }

    override init() {
        super.init()
        let tick = Timer(timeInterval: 0.8,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scan() }
        }
        tick.tolerance = 0.12
        RunLoop.main.add(tick,forMode:.common)
        timer = tick
    }

    private func scan() {
        if visible && isPlaying && length > 0 {
            let time = audio?.currentTime ?? (base.time + max(0, -base.stamp.timeIntervalSinceNow))
            elapsed = min(length, time)
        }
        guard !scanning else { return }
        scanning = true
        outputs.async { [weak self] in
            let clients = AudioOutputs.clients()
            DispatchQueue.main.async {
                guard let self else { return }
                self.scanning = false
                self.detect(clients)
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
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let live = SourceSelection.music(clients, watching: videoID == nil ? nil : bundle).filter { app($0)?.activationPolicy == .regular }
        let fresh = live.subtracting(lastAudible)
        lastAudible = live
        let list = live.union(bundle.map { $0 == local ? [] : [$0] } ?? []).sorted()
        if list != playing { playing = list }
        if let chosen, !live.contains(chosen) { self.chosen = nil }
        let automatic = choice.choose(active:live,front:front,current:bundle), candidate = chosen ?? automatic
        if bundle == local {
            if audio?.isPlaying == true && fresh.intersection(SourceSelection.supported).isEmpty { return }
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
        if idle > (SourceSelection.supported.contains(id) ? 300 : 5) { clear(); return }
        if commandMessageUntil < Date(), notice != nil { notice = nil }
        if !audible && isPlaying { isPlaying = false }
        if !SourceSelection.supported.contains(id) {
            if isPlaying != audible { isPlaying = audible }
            return
        }
        let changed = wasRunning != audible
        wasRunning = audible
        let period = audible ? (visible ? 1.15 : 2.3) : (visible ? 3.0 : 14.0)
        if audible && (changed || denied) && !isPlaying { isPlaying = true }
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
        isPlaying = true
    }

    /// Shows another app that plays at the same time.
    func choose(_ id: String) {
        guard id != bundle else { return }
        chosen = id
        take(id)
        refresh()
    }
    func face(of id: String) -> (name: String, icon: NSImage?) { app(id).map { ($0.localizedName ?? id, $0.icon) } ?? (id, nil) }
    func isShown(_ id: String) -> Bool { id == bundle }

    private func fetch(id: String, pid: pid_t) {
        let token = version
        let previous = currentIdentity
        let video = videoID
        fetching = true
        lastPoll = Date()
        events.async { [weak self] in
            let result = Result<RemoteSong, Error> {
                if let source = AudioSource(rawValue:id) {
                    return try AudioBridge(source: source,pid:pid).snapshot(previous:previous)
                }
                guard let tab = try YouTubeBridge.read(browserID:id,previousID:video) else {
                    return RemoteSong(playing:true)
                }
                return RemoteSong(playing:tab.playing ?? true, title:tab.title,artist:tab.artist,
                                  length:tab.duration,elapsed:tab.elapsed,coverURL:tab.thumbnail,
                                  videoID:tab.videoID,musicSite:tab.isMusic)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.version == token, self.bundle == id else { return }
                self.fetching = false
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
        if let audio {
            if audio.isPlaying { audio.pause() } else { audio.play() }
            isPlaying = audio.isPlaying
        } else { send(.toggle) }
    }
    func previous() { if bundle == local { playFile(index-1) } else { send(.previous) } }
    func next() { if bundle == local { playFile(index+1) } else { send(.next) } }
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

    private func send(_ command: PlayerCommand) {
        let id = bundle ?? ""
        let pid = app(id)?.processIdentifier
        let video = videoID
        let restricted = denied
        version += 1
        let token = version
        fetching = true
        events.async { [weak self] in
            var handled = false
            if !restricted, let source = AudioSource(rawValue:id), let pid {
                do { try AudioBridge(source:source,pid:pid).perform(command); handled = true }
                catch { handled = false }
            } else if let video, !restricted {
                handled = YouTubeBridge.control(browserID:id, videoID:video, command:command.name, seconds:command.seconds)
            }
            if !handled { handled = SystemTransport.perform(command) }
            let success = handled
            DispatchQueue.main.asyncAfter(deadline:.now()+0.24) { [weak self] in
                guard let self, self.version == token else { return }
                self.fetching = false
                if !success {
                    self.notice = .commandUnavailable
                    self.commandMessageUntil = Date(timeIntervalSinceNow:3)
                }
                self.refresh()
            }
        }
    }

    private func clear() {
        audio?.stop()
        audio = nil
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
        guard let track = try? AVAudioPlayer(contentsOf: url), track.play() else {
            notice = .playbackFailed
            commandMessageUntil = Date(timeIntervalSinceNow:4)
            return
        }
        notice = nil
        audio = track
        track.delegate = self
        length = track.duration
        isPlaying = true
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
            if self.index + 1 < self.queue.count { self.next() }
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
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                let dusk = [Color(red: 0.53, green: 0.35, blue: 1), Color(red: 0.98, green: 0.55, blue: 0.71), Color(red: 1, green: 0.80, blue: 0.56)]
                LinearGradient(colors: dusk, startPoint: .topLeading, endPoint: .bottomTrailing)
                ZStack {
                    let black = Color(red: 0.095, green: 0.065, blue: 0.17)
                    Circle().fill(AngularGradient(colors: [black, playerPurple.opacity(0.65), black, black,
                                                           .white.opacity(0.28), black, black],
                                                  center: .center, angle: .degrees(-25)))
                        .background(black, in: Circle())
                    ForEach(0..<9, id: \.self) { i in
                        Circle().strokeBorder(.white.opacity(0.095), lineWidth: max(0.45, size*0.004))
                            .padding(size * (0.03 + CGFloat(i)*0.024))
                    }
                    Circle().fill(LinearGradient(colors: dusk, startPoint: .top, endPoint: .bottom))
                        .frame(width: size * 0.32)
                    Circle().fill(black).frame(width: size * 0.085)
                }.frame(width: size*0.87, height: size*0.87)
                    .shadow(color: .black.opacity(0.36), radius: size*0.04, y: size*0.035)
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
            if player.denied {
                Button(tr("Дати доступ ↗", "Allow access ↗")) { player.permissions() }
                    .buttonStyle(.plain).foregroundStyle(playerPurple).keySpot("music.access", round: 6) { player.permissions() }
            } else if let notice = player.notice {
                Text(notice.message).foregroundStyle(.orange)
            } else if player.bundle == nil {
                Text(full ? tr("Увімкни трек у плеєрі або на YouTube", "Play a song in a music app or on YouTube") : tr("Увімкни трек на Mac", "Play music on your Mac"))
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
                        Text(player.isPlaying ? tr("Відтворюється", "Playing") : tr("Пауза", "Paused")).foregroundStyle(.white.opacity(0.6))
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
