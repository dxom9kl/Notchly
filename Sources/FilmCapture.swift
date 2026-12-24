import AppKit
import AVFoundation
import ScreenCaptureKit

enum FilmDevice {
    static func list(_ kind:AVMediaType) -> [(String,String)] {
        let types:[AVCaptureDevice.DeviceType] = kind == .video ? [.builtInWideAngleCamera,.external,.continuityCamera]:[.microphone,.external]
        return AVCaptureDevice.DiscoverySession(deviceTypes:types,mediaType:kind,position:.unspecified).devices
            .map { ($0.uniqueID,$0.localizedName) }
    }
    static func access(_ plan:FilmLivePlan) async throws {
        if plan.microphone {
            guard await AVCaptureDevice.requestAccess(for:.audio) else { throw FilmError.microphone }
        }
        try Task.checkCancellation()
        if plan.camera {
            guard await AVCaptureDevice.requestAccess(for:.video) else { throw FilmError.camera }
        }
    }
    static func available(_ id:String?,kind:AVMediaType) -> AVCaptureDevice? {
        if let id,!id.isEmpty { return AVCaptureDevice(uniqueID:id).flatMap { $0.hasMediaType(kind) ? $0:nil } }
        return AVCaptureDevice.default(for:kind)
    }
}

/// A single producer queue feeds the writer and the telemetry clock. No
/// raw sample buffers cross onto the main thread or an unbounded task list.
final class FilmCapture:NSObject,SCStreamOutput,SCStreamDelegate,AVCaptureVideoDataOutputSampleBufferDelegate,AVCaptureAudioDataOutputSampleBufferDelegate,@unchecked Sendable {
    let queue = DispatchQueue(label:"studio.record.samples",qos:.userInitiated)
    private let devices = DispatchQueue(label:"studio.record.devices",qos:.userInitiated)
    private let plan:FilmLivePlan
    private let sink:FilmLiveWriter
    private let session = AVCaptureSession()
    // A separate AVCaptureSession pins one input for this recording.
    // Losing it never invalidates ScreenCaptureKit or the camera preview.
    private let microphone:AVCaptureSession?
    private let microphoneLost:@Sendable ()->Void
    private var stream:SCStream?
    private var listening = true
    private var alerted = false
    private var notices = [NSObjectProtocol]()
    private let issue:@Sendable (Error)->Void
    var previewSession:AVCaptureSession { session }

    init(plan:FilmLivePlan,file:URL,microphoneLost:@escaping @Sendable ()->Void,issue:@escaping @Sendable (Error)->Void) throws {
        microphone = plan.microphone ? AVCaptureSession():nil
        self.microphoneLost = microphoneLost
        self.plan = plan;self.issue = issue;sink = try FilmLiveWriter(url:file,plan:plan)
        super.init()
    }
    private var needsSession:Bool {
        plan.camera || plan.microphone
    }
    @MainActor func start(on surface:StudioSurface) async throws {
        let options = surface.configuration()
        options.width = Int(plan.size.width);options.height = Int(plan.size.height)
        options.pixelFormat = kCVPixelFormatType_32BGRA
        options.queueDepth = plan.fps > 60 ? 5:4
        options.minimumFrameInterval = CMTime(value:1,timescale:Int32(plan.fps))
        options.showsCursor = false
        options.capturesAudio = plan.system
        if plan.system {
            options.sampleRate = 48000;options.channelCount = 2
            options.excludesCurrentProcessAudio = true
        }
        if #available(macOS 15,*) { options.captureMicrophone = false }
        let stream = SCStream(filter:surface.filter,configuration:options,delegate:self)
        try stream.addStreamOutput(self,type:.screen,sampleHandlerQueue:queue)
        if plan.system { try stream.addStreamOutput(self,type:.audio,sampleHandlerQueue:queue) }
        self.stream = stream
        try Task.checkCancellation()
        if needsSession {
            let mic:AVCaptureDevice? = try await withCheckedThrowingContinuation { reply in
                devices.async { [self] in
                    do {
                        if plan.camera {
                            try prepareCamera()
                            session.startRunning()
                            guard session.isRunning else { throw FilmError.camera }
                        }
                        var input:AVCaptureDevice?
                        if let microphone {
                            input = try prepareMicrophone(microphone)
                            microphone.startRunning()
                            guard microphone.isRunning else { throw FilmError.microphone }
                        }
                        reply.resume(returning:input)
                    } catch { reply.resume(throwing:error) }
                }
            }
            let notices = NotificationCenter.default
            for name in [AVCaptureSession.runtimeErrorNotification,AVCaptureSession.wasInterruptedNotification] {
                if plan.camera {
                    self.notices.append(notices.addObserver(forName:name,object:session,queue:nil) { [weak self] _ in
                        self?.warn(FilmError.camera)
                    })
                }
                if let microphone {
                    self.notices.append(notices.addObserver(forName:name,object:microphone,queue:nil) { [weak self] _ in
                        self?.disconnectMicrophone()
                    })
                }
            }
            if let mic {
                self.notices.append(notices.addObserver(forName:AVCaptureDevice.wasDisconnectedNotification,object:mic,queue:nil) { [weak self] _ in
                    self?.disconnectMicrophone()
                })
                if !mic.isConnected { disconnectMicrophone() }
            }
        }
        try Task.checkCancellation()
        try await stream.startCapture()
    }

    private func prepareCamera() throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard let device = FilmDevice.available(plan.cameraID,kind:.video) else { throw FilmError.camera }
        let input = try AVCaptureDeviceInput(device:device)
        guard session.canAddInput(input) else { throw FilmError.camera }
        session.addInput(input)
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        let camera = AVCaptureVideoDataOutput()
        camera.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA]
        camera.alwaysDiscardsLateVideoFrames = true
        guard session.canAddOutput(camera) else { throw FilmError.camera }
        session.addOutput(camera)
        camera.setSampleBufferDelegate(self,queue:queue)
        if let link = camera.connection(with:.video),link.isVideoMirroringSupported {
            link.automaticallyAdjustsVideoMirroring = false
            link.isVideoMirrored = false
        }
    }

    private func prepareMicrophone(_ session:AVCaptureSession) throws -> AVCaptureDevice {
        guard let device = FilmDevice.available(plan.micID,kind:.audio) else { throw FilmError.microphone }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        let input = try AVCaptureDeviceInput(device:device)
        guard session.canAddInput(input) else { throw FilmError.microphone }
        session.addInput(input)
        let audio = AVCaptureAudioDataOutput()
        guard session.canAddOutput(audio) else { throw FilmError.microphone }
        session.addOutput(audio)
        audio.setSampleBufferDelegate(self,queue:queue)
        return device
    }
    private func disconnectMicrophone() {
        queue.async { [weak self] in
            guard let self,listening,sink.disconnectMicrophone(),let microphone else { return }
            microphoneLost()
            devices.async { if microphone.isRunning { microphone.stopRunning() } }
        }
    }

    private func reportIfNeeded() {
        if let problem = sink.failure,!alerted,listening { alerted = true;issue(problem) }
    }
    private func warn(_ error:Error) {
        queue.async { [weak self] in
            guard let self,listening,!alerted else { return }
            alerted = true;issue(error)
        }
    }
    func stream(_ stream:SCStream,didStopWithError error:Error) { warn(error) }
    func stream(_ stream:SCStream,didOutputSampleBuffer sampleBuffer:CMSampleBuffer,of type:SCStreamOutputType) {
        guard listening,sampleBuffer.isValid else { return }
        let channel:FilmChannel
        if type == .screen {
            if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]],
               let code = attachments.first?[.status] as? Int,let status = SCFrameStatus(rawValue:code) {
                guard status == .complete || status == .started else { return }
            }
            channel = .screen
        } else if type == .audio { channel = .system }
        else { return }
        sink.feed(sampleBuffer,source:channel,received:FilmLiveWriter.hostTime())
        reportIfNeeded()
    }
    func captureOutput(_ output:AVCaptureOutput,didOutput sampleBuffer:CMSampleBuffer,from connection:AVCaptureConnection) {
        guard listening else { return }
        let channel:FilmChannel = output is AVCaptureVideoDataOutput ? .camera:.microphone
        sink.feed(sampleBuffer,source:channel,received:FilmLiveWriter.hostTime())
        reportIfNeeded()
    }

    func sample(point:CGPoint?,down:Bool,lens:FilmLens?) {
        let time = FilmLiveWriter.hostTime()
        queue.async { [self] in
            guard listening else { return }
            if let point { sink.pointer(point,pressed:down,host:time) }
            if let lens { sink.lens(center:lens.center,size:lens.size,host:time) }
        }
    }
    func label(_ title:String) {
        let now = FilmLiveWriter.hostTime()
        queue.async { [self] in if listening { sink.key(title,host:now) } }
    }
    func pause(_ on:Bool) {
        let now = FilmLiveWriter.hostTime()
        queue.async { [self] in if listening { if on { sink.pause(now) } else { sink.resume(now) } } }
    }
    func progress() async -> (elapsed:Double,frames:Int,dropped:Int) {
        await withCheckedContinuation { reply in
            queue.async { [self] in
                let now = FilmLiveWriter.hostTime()
                if listening { sink.catchUp(now) }
                reply.resume(returning:(sink.clock.elapsed(now),sink.frames,sink.dropped))
            }
        }
    }

    @MainActor private func halt() async {
        notices.forEach(NotificationCenter.default.removeObserver);notices = []
        await withCheckedContinuation { reply in queue.async { [self] in listening = false;reply.resume() } }
        if let stream {
            try? await stream.stopCapture()
            try? stream.removeStreamOutput(self,type:.screen)
            if plan.system { try? stream.removeStreamOutput(self,type:.audio) }
        }
        stream = nil
        if needsSession {
            await withCheckedContinuation { reply in
                devices.async { [self] in
                    for device in [session,microphone].compactMap({ $0 }) {
                        if device.isRunning { device.stopRunning() }
                        for output in device.outputs {
                            (output as? AVCaptureVideoDataOutput)?.setSampleBufferDelegate(nil,queue:nil)
                            (output as? AVCaptureAudioDataOutput)?.setSampleBufferDelegate(nil,queue:nil)
                            device.removeOutput(output)
                        }
                        for input in device.inputs { device.removeInput(input) }
                    }
                    reply.resume()
                }
            }
        }
    }
    @MainActor func cancel() async {
        await halt()
        sink.abort()
    }
    @MainActor func end() async throws -> FilmRaw {
        let now = FilmLiveWriter.hostTime()
        await halt()
        return try await sink.finish(at:now)
    }
}
