import AppKit
import AVFoundation
import Combine
import QuartzCore

struct FilmPreview {
    let image:CGImage
    let art:CGRect
    let transform:CGAffineTransform
    let lens:CGRect?
    let time:Double
}

/// A single preview decoder. A seek rebuilds the reader only for a backward
/// jump or a long skip. A canceled drag never leaves a queue of frames.
actor FilmFrames {
    let source:FilmSource
    let camera:FilmSource?
    private let signals:FilmSignals
    private var head:FilmReadHead?
    private var face:FilmReadHead?
    private var compositor:FilmRenderer?
    private var stamp = -1.0

    init(_ movie:FilmOpened) {
        source = movie.source;camera = movie.camera;signals = movie.project.signals
    }
    func idle() { head = nil;face = nil;compositor = nil;stamp = -1 }
    func image(edit:FilmEdit,at t:Double,side:Int,original:Bool) throws -> FilmPreview {
        try Task.checkCancellation()
        let time = min(max(0,t),max(0,source.duration-0.0001))
        if time < stamp || time-stamp>1.2 { head = nil;face = nil }
        let reader = try head ?? FilmReadHead(source,from:time)
        head = reader
        let picture = try reader.picture(at:time)
        stamp = time
        try Task.checkCancellation()
        let size = FilmExport().output(source.size,edit,preview:side)
        if original {
            // The crop tool shows the unframed, uncropped media, keeping
            // redactions visible while adjusting the bounds of the crop.
            var flat = FilmEdit(source.duration)
            flat.blocks = edit.blocks.filter { $0.effect == .mask }
            flat.style.cursor = .hidden;flat.style.click = .none;flat.style.keys = false
            let output = FilmExport().output(source.size,flat,preview:side)
            guard let renderer = FilmRenderer(edit:flat,signals:.init(),source:source.size,output:output,duration:source.duration),
                  let photo = renderer.image(picture,at:time) else { throw FilmError.empty }
            return FilmPreview(image:photo,art:renderer.art,transform:renderer.transform(at:time),lens:nil,time:time)
        }
        if compositor?.edit != edit || compositor?.output != size {
            compositor = FilmRenderer(edit:edit,signals:signals,source:source.size,output:size,duration:source.duration)
        }
        var second:CGImage?
        if edit.style.camera,let camera {
            let faceTime = min(time,max(0,camera.duration-0.0001))
            let current = try face ?? FilmReadHead(camera,from:faceTime)
            face = current
            second = try current.picture(at:faceTime)
        }
        try Task.checkCancellation()
        guard let renderer = compositor,let image = renderer.image(picture,camera:second,at:time) else { throw FilmError.empty }
        return FilmPreview(image:image,art:renderer.art,transform:renderer.transform(at:time),
                           lens:second == nil ? nil:renderer.lens(at:time),time:time)
    }
}

@MainActor
final class FilmTransport:ObservableObject {
    let source:FilmSource
    let frames:FilmFrames
    @Published private(set) var frame:FilmPreview?
    @Published private(set) var loading = false
    private var indicator:Task<Void,Never>?
    @Published private(set) var time:Double = 0
    @Published private(set) var offset:Double = 0
    @Published private(set) var playing = false
    @Published private(set) var muted = false
    @Published private(set) var timeline:FilmTimeline
    @Published private(set) var strips = [CGImage]()
    @Published private(set) var waveform = [CGFloat]()
    private(set) var edit:FilmEdit
    private var original = false
    private var refresh:Task<Void,Never>?
    private var playback:Task<Void,Never>?
    private var waveformTask:Task<[CGFloat],Never>?
    private var background:Task<Void,Never>?
    private var speaker:AVPlayer?
    private var generation:UInt = 0
    private var closed = false
    var report:(String)->Void = { _ in }
    var frameTime:Double { 1/max(1,source.fps) }

    init(_ movie:FilmOpened) {
        source = movie.source;edit = movie.project.edit
        frames = FilmFrames(movie)
        timeline = FilmTimeline(movie.project.edit)
        time = timeline.source(0)
    }

    func begin() {
        guard !closed else { return }
        render()
        guard background == nil else { return }
        if let movie = source.movie,!movie.tracks.isEmpty {
            waveformTask = Task.detached(priority:.utility) { [duration=source.duration] in
                FilmSound.waveform(movie,duration:duration,bins:720)
            }
        }
        background = Task { @MainActor [weak self,source,waveformTask] in
            let n = min(28,max(6,Int(ceil(source.duration*2))))
            for i in 0..<n {
                if Task.isCancelled { return }
                let t = source.duration*(Double(i)+0.25)/Double(n)
                if let image = try? await source.preview(at:t,side:144),!Task.isCancelled {
                    self?.strips.append(image)
                }
            }
            if let values = await waveformTask?.value,!Task.isCancelled { self?.waveform = values }
        }
    }
    func update(_ edit:FilmEdit,original:Bool = false) {
        stop()
        self.edit = edit;timeline = FilmTimeline(edit)
        self.original = original
        time = min(source.duration,max(0,time))
        offset = timeline.target(time)
        render()
    }
    func waitForFrame() async {
        while !closed {
            let current = generation
            await refresh?.value
            if generation == current { return }
        }
    }
    private func render() {
        guard !closed else { return }
        refresh?.cancel()
        generation &+= 1
        let token = generation
        indicator?.cancel()
        indicator = Task { @MainActor [weak self] in
            do { try await Task.sleep(for:.milliseconds(100)) } catch { return }
            if let self,self.generation == token { self.loading = true }
        }
        // The end already belongs to what was cut off. The last picture of the film is just before it.
        let ends = !original && offset > 0 && offset >= timeline.duration && timeline.piece(offset)?.hold == false
        let shown = ends ? max(edit.start,time-min(frameTime,timeline.duration)/2):time
        refresh = Task { @MainActor [weak self,frames,edit,original] in
            defer {
                if let self,self.generation == token {
                    self.indicator?.cancel()
                    self.loading = false
                }
            }
            do {
                try Task.checkCancellation()
                let frame = try await frames.image(edit:edit,at:shown,side:1550,original:original)
                guard let self,!Task.isCancelled,token == generation else { return }
                self.frame = frame
            } catch where !Task.isCancelled { self?.report(error.localizedDescription) }
            catch {}
        }
    }
    func seek(_ t:Double) {
        guard t.isFinite else { return }
        stop()
        time = min(source.duration,max(0,t))
        offset = timeline.target(time)
        render()
    }
    func seekOutput(_ t:Double) {
        guard t.isFinite else { return }
        stop()
        offset = min(timeline.duration,max(0,t))
        time = timeline.source(offset)
        render()
    }
    func advance(_ seconds:Double) { seekOutput(offset+seconds) }
    func jump(forward:Bool) {
        let cuts = edit.blocks.flatMap { [$0.start,$0.end] }+[edit.start,edit.end]
        if forward { seek(cuts.filter { $0>time+0.0001 }.min() ?? edit.end) }
        else { seek(cuts.filter { $0<time-0.0001 }.max() ?? edit.start) }
    }
    func mute() { muted.toggle();speaker?.isMuted = muted }
    func toggle() { if playing { stop();render() } else { play() } }

    private func play() {
        guard !closed,!original,!playing,timeline.usable else { return }
        if offset >= timeline.duration-0.0001 || time < edit.start || time >= edit.end { offset = 0 }
        refresh?.cancel();indicator?.cancel();loading = false
        generation &+= 1
        playing = true
        let token = generation
        playback = Task { @MainActor [weak self,source,edit,timeline,offset,frames] in
            do {
                let from = offset
                let sound = try await FilmSound.prepare(source,edit,timeline)
                try Task.checkCancellation()
                let audio:AVPlayer?
                if let sound {
                    let item = AVPlayerItem(asset:sound.composition)
                    item.audioMix = sound.mix(Array(sound.channels.indices))
                    let player = AVPlayer(playerItem:item)
                    player.automaticallyWaitsToMinimizeStalling = false
                    self?.speaker = player
                    let ready = await player.seek(to:.film(from),toleranceBefore:.zero,toleranceAfter:.zero)
                    try Task.checkCancellation()
                    player.isMuted = self?.muted ?? true
                    if ready { player.play() }
                    audio = ready ? player:nil
                } else { audio = nil }
                let began = CACurrentMediaTime()
                let step = 1/min(60,max(24,source.fps))
                while !Task.isCancelled {
                    let started = CACurrentMediaTime()
                    let elapsed = started-began
                    var position = from+elapsed
                    if let stamp = audio?.currentTime().seconds,stamp.isFinite,stamp >= from-0.02,
                       abs(stamp-position)<0.32,stamp<timeline.duration-0.01 {
                        position = max(from,stamp)
                    }
                    guard position < timeline.duration else { break }
                    let time = timeline.source(position)
                    let image = try await frames.image(edit:edit,at:time,side:1152,original:false)
                    guard !Task.isCancelled,let self,token == generation else { return }
                    self.frame = image;self.time = time;self.offset = position
                    let remaining = started+step-CACurrentMediaTime()
                    if remaining > 0 { try await Task.sleep(for:.seconds(remaining)) }
                    else { await Task.yield() }
                }
                guard !Task.isCancelled,let self,token == generation else { return }
                self.seekOutput(timeline.duration)
            } catch where !Task.isCancelled {
                self?.stop()
                self?.report(error.localizedDescription)
            } catch {}
        }
    }
    func stop() {
        playback?.cancel();playback = nil
        speaker?.pause();speaker = nil
        playing = false
    }
    func close() {
        closed = true
        stop();refresh?.cancel();indicator?.cancel()
        waveformTask?.cancel();background?.cancel()
        background = nil;waveformTask = nil
        Task { [frames] in await frames.idle() }
    }
}
