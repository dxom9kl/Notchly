import Foundation
import AVFoundation

enum FilmChannel:CaseIterable {
    case screen,system,microphone,camera
}

struct FilmLivePlan:Equatable {
    var size:CGSize
    var fps:Int
    var system = false
    var microphone = false
    var camera = false
    var micID:String?
    var cameraID:String?
    var inputs:[FilmChannel] {
        var list:[FilmChannel] = [.screen]
        if system { list.append(.system) }
        if microphone { list.append(.microphone) }
        if camera { list.append(.camera) }
        return list
    }
    var valid:Bool {
        size.studioAllowed && min(size.width,size.height) >= 16 && max(size.width,size.height) <= 8192 &&
        size.width.truncatingRemainder(dividingBy:2) == 0 && size.height.truncatingRemainder(dividingBy:2) == 0 &&
        [15,24,30,60,120].contains(fps)
    }
    static func even(_ raw:CGSize) -> CGSize {
        CGSize(width:(raw.width/2).rounded(.down)*2,height:(raw.height/2).rounded(.down)*2)
    }
}

struct FilmRaw {
    let url:URL
    let camera:URL?
    let signals:FilmSignals
    let duration:Double
    let frames:Int
    let channels:[FilmChannel]
    let dropped:Int
    var lostMicrophone = false
}

/// Owned by one serial media queue. The UI sends pause, resume, keyboard
/// labels and pointer samples to that queue as well, in host-clock order.
final class FilmLiveWriter {
    let url:URL
    let plan:FilmLivePlan
    private let writer:AVAssetWriter
    private let video:AVAssetWriterInput
    private let adaptor:AVAssetWriterInputPixelBufferAdaptor
    private let faceURL:URL
    private var face:AVAssetWriter?
    private var faceInput:AVAssetWriterInput?
    private var faceAdaptor:AVAssetWriterInputPixelBufferAdaptor?
    private var audio = [FilmChannel:AVAssetWriterInput]()
    private var offsets = [FilmChannel:Double]()
    private var last = [FilmChannel:CMTime]()
    private var formats = [FilmChannel:CMFormatDescription]()
    private var lastImage:CVPixelBuffer?
    /// Came during a pause or while the encoder was busy. On a calm screen no other picture follows.
    private var waiting:CVPixelBuffer?
    private var finalized = false
    private(set) var clock = FilmClock()
    private(set) var frames = 0
    private(set) var dropped = 0
    private(set) var lostMicrophone = false
    @discardableResult
    func disconnectMicrophone() -> Bool {
        guard plan.microphone,!lostMicrophone,!finalized else { return false }
        lostMicrophone = true
        closeLostInput()
        return true
    }
    private func closeLostInput() {
        guard lostMicrophone,clock.start != nil,writer.status == .writing else { return }
        // Don't make the primary track wait forever for a disconnected input.
        audio.removeValue(forKey:.microphone)?.markAsFinished()
    }
    private(set) var signals = FilmSignals()
    private(set) var failure:Error?
    static func hostTime() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    init(url:URL,plan:FilmLivePlan) throws {
        guard plan.valid,url.isFileURL,url.pathExtension.lowercased() == "mov" else { throw FilmError.format }
        self.plan = plan;self.url = url
        self.faceURL = url.deletingPathExtension().appendingPathExtension("camera.mov")
        let fm = FileManager.default
        guard !fm.fileExists(atPath:url.path),!fm.fileExists(atPath:faceURL.path) else { throw FilmError.output }
        let writer = try AVAssetWriter(outputURL:url,fileType:.mov)
        self.writer = writer
        var encoding = FilmExport()
        encoding.fps = plan.fps
        let settings = FilmCodec.settings(size:plan.size,profile:encoding)
        guard writer.canApply(outputSettings:settings,forMediaType:.video) else { throw FilmError.format }
        let input = AVAssetWriterInput(mediaType:.video,outputSettings:settings)
        input.expectsMediaDataInRealTime = true
        video = input
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:FilmCodec.pixels(plan.size))
        guard writer.canAdd(input) else { throw FilmError.format }
        writer.add(input)
        for lane in plan.inputs where lane == .microphone || lane == .system {
            let input = AVAssetWriterInput(mediaType:.audio,outputSettings:FilmSound.aac)
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw FilmError.format }
            writer.add(input);audio[lane] = input
        }
        // Fragmented working files retain completed fragments if the user
        // loses power. The final MP4 is encoded separately.
        writer.movieFragmentInterval = .film(4)
        guard writer.startWriting() else { throw writer.error ?? FilmError.output }
    }
    func pause(_ now:Double) { if !finalized { clock.pause(now) } }
    func resume(_ now:Double) { if !finalized { clock.resume(now);catchUp(now) } }
    /// Also called with the clock of the controls, a few times a second.
    func catchUp(_ now:Double) {
        guard let waiting,!finalized,clock.pausedAt == nil,video.isReadyForMoreMediaData else { return }
        image(waiting,source:.screen,host:now)
    }
    func pointer(_ position:CGPoint,pressed:Bool,host:Double) {
        guard !finalized,let t = clock.sample(host) else { return }
        signals.point(.init(t:t,position:position,pressed:pressed))
    }
    func key(_ label:String,host:Double) {
        guard !finalized,let t = clock.sample(host),!label.isEmpty,label.count <= 48,
              t >= (signals.labels.last?.t ?? 0),signals.labels.count < 100000 else { return }
        signals.labels.append(.init(t:t,label:label))
    }
    func lens(center:CGPoint,size:CGFloat,host:Double) {
        guard !finalized,plan.camera,let t = clock.sample(host),center.filmValid,(0.02...1).contains(size),
              t >= (signals.cameras.last?.t ?? 0),signals.cameras.count < 100000 else { return }
        if let hint = signals.cameras.last,hint.center == center,hint.size == size { return }
        signals.cameras.append(.init(t:t,center:center,size:size))
    }
    func feed(_ sample:CMSampleBuffer,source:FilmChannel,received host:Double) {
        guard !finalized,failure == nil,sample.isValid,sample.dataReadiness == .ready,
              source != .microphone || (plan.microphone && !lostMicrophone),
              source != .system || plan.system else { return }
        let time = sample.presentationTimeStamp.seconds
        guard host.isFinite,time.isFinite else { return }
        if offsets[source] == nil {
            // AVCapture devices and ScreenCaptureKit usually use the same
            // timebase. Calibrate once if a driver supplies relative time.
            offsets[source] = abs(host-time) < 2 ? 0:host-time
        }
        // A new output route can restart the system audio timebase.
        // Keep gaps on the host timeline, never shift a paused sample forward.
        if source == .system,let offset = offsets[source],clock.pausedAt == nil,
           let prior = last[source],abs(time+offset-host) > 2,let now = clock.sample(host),
           now > prior.seconds,time < 1 {
            offsets[source] = host-time
        }
        let stamp = time+(offsets[source] ?? 0)
        if source == .screen || source == .camera {
            if let buffer = sample.imageBuffer { image(buffer,source:source,host:stamp) }
            return
        }
        guard let input = audio[source],let now = clock.sample(stamp),input.isReadyForMoreMediaData else { return }
        // Other apps may change the format of a microphone. The writer can't follow: another rate changes
        // the voice, another number of channels ends the whole recording.
        if let format = sample.formatDescription {
            if let first = formats[source],!CMFormatDescriptionEqual(first,otherFormatDescription:format) {
                if source == .microphone { disconnectMicrophone() }
                return
            }
            formats[source] = format
        }
        let pts = CMTime.film(now)
        if let old = last[source],pts <= old { return }
        guard let copy = Self.retime(sample,to:pts) else { failure = FilmError.stream;return }
        if input.append(copy) { last[source] = pts }
        else { failure = writer.error ?? FilmError.stream }
    }

    func image(_ buffer:CVPixelBuffer,source:FilmChannel,host:Double) {
        guard !finalized,failure == nil,host.isFinite,source == .screen || source == .camera else { return }
        let size = CGSize(width:CVPixelBufferGetWidth(buffer),height:CVPixelBufferGetHeight(buffer))
        if source == .screen,clock.start == nil {
            guard size == plan.size else { failure = FilmError.format;return }
            writer.startSession(atSourceTime:.zero)
            clock.begin(host)
            closeLostInput()
        }
        if source == .screen,size == plan.size { waiting = buffer }
        guard let seconds = clock.sample(host) else { return }
        let time = CMTime.film(seconds)
        guard last[source].map({ time > $0 }) ?? true else { return }
        if source == .camera,plan.camera {
            do {
                if faceInput == nil { try prepareCamera(size) }
                guard faceInput?.isReadyForMoreMediaData == true else { return }
                if faceAdaptor?.append(buffer,withPresentationTime:time) == true { last[source] = time }
                else { failure = face?.error ?? FilmError.camera }
            } catch { failure = error }
        } else if source == .screen {
            guard size == plan.size else { failure = FilmError.format;return }
            guard video.isReadyForMoreMediaData else { dropped += 1;return }
            if adaptor.append(buffer,withPresentationTime:time) {
                last[source] = time;lastImage = buffer;waiting = nil;frames += 1
            } else { failure = writer.error ?? FilmError.stream }
        }
    }
    private func prepareCamera(_ size:CGSize) throws {
        let writer = try AVAssetWriter(outputURL:faceURL,fileType:.mov)
        var profile = FilmExport()
        profile.fps = min(30,plan.fps)
        let settings = FilmCodec.settings(size:size,profile:profile)
        let input = AVAssetWriterInput(mediaType:.video,outputSettings:settings)
        input.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:FilmCodec.pixels(size))
        guard writer.canAdd(input) else { throw FilmError.camera }
        writer.add(input)
        writer.movieFragmentInterval = .film(4)
        guard writer.startWriting() else { throw writer.error ?? FilmError.camera }
        writer.startSession(atSourceTime:.zero)
        face = writer;faceInput = input;faceAdaptor = adaptor
    }

    private static func retime(_ sample:CMSampleBuffer,to stamp:CMTime) -> CMSampleBuffer? {
        var n = 0
        guard CMSampleBufferGetSampleTimingInfoArray(sample,entryCount:0,arrayToFill:nil,entriesNeededOut:&n) == noErr,
              n >= 1,n < 65536 else { return nil }
        var timings = [CMSampleTimingInfo](repeating:.init(),count:n)
        guard CMSampleBufferGetSampleTimingInfoArray(sample,entryCount:n,arrayToFill:&timings,entriesNeededOut:nil) == noErr else { return nil }
        let shift = stamp-sample.presentationTimeStamp
        for i in timings.indices {
            timings[i].presentationTimeStamp = timings[i].presentationTimeStamp+shift
            if timings[i].decodeTimeStamp.isValid { timings[i].decodeTimeStamp = timings[i].decodeTimeStamp+shift }
        }
        var copy:CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(allocator:kCFAllocatorDefault,sampleBuffer:sample,
            sampleTimingEntryCount:n,sampleTimingArray:&timings,sampleBufferOut:&copy) == noErr else { return nil }
        return copy
    }

    func abort() {
        guard !finalized else { return }
        finalized = true
        if writer.status == .writing { writer.cancelWriting() }
        if face?.status == .writing { face?.cancelWriting() }
        try? FileManager.default.removeItem(at:url)
        try? FileManager.default.removeItem(at:faceURL)
    }
    /// Called once, after capture output queues have drained. Keep a complete
    /// primary file even if the optional camera disconnected before stop.
    func finish(at host:Double) async throws -> FilmRaw {
        guard !finalized else { throw FilmError.aborted }
        guard frames > 0,let time = last[.screen] else {
            abort();throw failure ?? FilmError.empty
        }
        finalized = true
        let duration = max(time.seconds+1/Double(plan.fps),clock.elapsed(host))
        let end = CMTime.film(duration)
        // What was on the screen during a pause stays out of the film.
        if clock.pausedAt == nil,let waiting { lastImage = waiting }
        waiting = nil
        if writer.status == .writing {
            let stamp = CMTime.film(duration-1/Double(plan.fps))
            if stamp > time+CMTime.film(0.0001),let lastImage,video.isReadyForMoreMediaData {
                _ = adaptor.append(lastImage,withPresentationTime:stamp)
            }
            lastImage = nil
            video.markAsFinished()
            for input in audio.values { input.markAsFinished() }
            writer.endSession(atSourceTime:end)
        }
        if let face,face.status == .writing {
            if last[.camera] != nil { faceInput?.markAsFinished();face.endSession(atSourceTime:end) }
            else { face.cancelWriting() }
        }
        if writer.status == .writing { await writer.finishWriting() }
        if let face,face.status == .writing { await face.finishWriting() }
        var length = duration
        if writer.status != .completed {
            // Every four seconds are finished on their own. Better without the end than nothing at all.
            guard let rest = try? await FilmSource.load(url) else { throw writer.error ?? failure ?? FilmError.output }
            length = rest.duration
        }
        let secondary = face?.status == .completed ? faceURL:nil
        if secondary == nil { try? FileManager.default.removeItem(at:faceURL) }
        return .init(url:url,camera:secondary,signals:signals,duration:length,frames:frames,
                     channels:plan.inputs.filter { last[$0] != nil },dropped:dropped,lostMicrophone:lostMicrophone)
    }
}
