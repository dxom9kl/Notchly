import AppKit
import SwiftUI
import CoreAudio
import AVFoundation

@MainActor
final class DockAudio: ObservableObject {
    @Published private(set) var output: VolumeLevel?
    @Published private(set) var muted: Bool?
    @Published private(set) var canMove = false
    @Published private(set) var canMute = false
    @Published private(set) var canSilence = false
    private weak var controller: Volume?
    private var input: AudioObjectID?
    private var watch: Task<Void,Never>?
    private var last: Set<DockWidget> = []

    func use(_ ids:Set<DockWidget>,volume:Volume) {
        controller = volume
        let active = ids.intersection([.output,.volume,.player,.miniPlayer,.track,.switches,.muteMic,.voice])
        if active == last { return }
        last = active
        volume.watchedByDock = !active.isEmpty
        volume.observed = { [weak self] level in self?.refresh(level) }
        watch?.cancel()
        if !active.isEmpty { refresh(volume.output) }
        if !active.isDisjoint(with:[.switches,.muteMic]) {
            watch = Task { [weak self] in
                while !Task.isCancelled {
                    self?.refreshInput()
                    do { try await Task.sleep(for:.seconds(3),tolerance:.milliseconds(450)) } catch { return }
                }
            }
        }
    }
    func refresh(_ level:VolumeLevel?) {
        output = level
        let current = SoundDevice.current()
        canMove = current.map(SoundDevice.canChange) ?? false
        canMute = current.map(SoundDevice.canMute) ?? false
    }
    func change(_ share:Double) { guard canMove else { return }; controller?.setOutput(.init(share:max(0,min(1,share)))) }
    func silence() { guard canMute,var level = output else { return }; level.muted.toggle(); controller?.setOutput(level) }

    private var muteAddress: AudioObjectPropertyAddress {
        .init(mSelector:kAudioDevicePropertyMute,mScope:kAudioObjectPropertyScopeInput,mElement:kAudioObjectPropertyElementMain)
    }
    private func refreshInput() {
        let key = AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDefaultInputDevice,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        let found = SoundDevice.read(key,of:AudioObjectID(kAudioObjectSystemObject),AudioObjectID(kAudioObjectUnknown))
        input = found
        var available = false, state: Bool?
        if let device = found, device != kAudioObjectUnknown {
            var address = muteAddress, ok: DarwinBoolean = false
            if AudioObjectIsPropertySettable(device,&address,&ok) == noErr { available = ok.boolValue }
            state = SoundDevice.read(address,of:device,UInt32(0)).map { $0 != 0 }
        }
        if available != canSilence { canSilence = available }
        if muted != state { muted = state }
    }
    func toggleMic() {
        refreshInput()
        guard let input,let muted,canSilence else { return }
        var v: UInt32 = muted ? 0:1
        var address = muteAddress
        if AudioObjectSetPropertyData(input,&address,0,nil,4,&v) == noErr { self.muted = !muted }
        else { refreshInput() }
    }
}

@MainActor
final class VoiceNotes: ObservableObject {
    @Published private(set) var began: Date?
    @Published private(set) var asking = false
    @Published private(set) var files: [URL] = []
    @Published private(set) var level: Double = 0
    @Published var error: String?
    private var recorder: AVAudioRecorder?
    private var meter: Task<Void,Never>?
    private var pending: UUID?
    var folder: URL {
        let base = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first!
        return base.appendingPathComponent((Bundle.main.bundleIdentifier ?? "Notchly")+"/Voice Notes",isDirectory:true)
    }
    func reload() {
        files = ((try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)) ?? [])
            .filter { $0.pathExtension == "m4a" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
    func record() {
        guard began == nil,!asking else { return }
        let ticket = UUID()
        error = nil; asking = true; pending = ticket
        Task { [self] in
            let ok = await AVCaptureDevice.requestAccess(for:.audio)
            guard pending == ticket else { return }
            asking = false; pending = nil
            guard ok else { error = tr("Надай доступ до мікрофона у системних параметрах.","Allow microphone access in System Settings."); return }
            do {
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                let date = Date().ISO8601Format().replacingOccurrences(of:":",with:"-")
                let url = folder.appendingPathComponent("\(date)-\(UUID().uuidString.prefix(4)).m4a")
                let audio = try AVAudioRecorder(url:url,settings:[AVFormatIDKey:kAudioFormatMPEG4AAC,AVSampleRateKey:44100,
                                                                  AVNumberOfChannelsKey:1,AVEncoderAudioQualityKey:AVAudioQuality.high.rawValue])
                audio.isMeteringEnabled = true
                guard audio.record() else { self.error = tr("Запис недоступний.","Recording is unavailable."); return }
                recorder = audio; began = Date()
                meter = Task { [weak self] in
                    while !Task.isCancelled {
                        guard audio.isRecording else { self?.stop(); return }
                        audio.updateMeters()
                        self?.level = min(1,max(0,(Double(audio.averagePower(forChannel:0))+52)/52))
                        do { try await Task.sleep(for:.milliseconds(90)) } catch { return }
                    }
                }
            } catch { self.error = error.localizedDescription }
        }
    }
    func stop() {
        pending = nil; asking = false
        guard recorder != nil else { return }
        meter?.cancel()
        recorder?.stop()
        recorder = nil; began = nil; level = 0; reload()
    }
}

struct VoiceNotesPanel: View {
    @ObservedObject var notes: VoiceNotes
    var body: some View {
        VStack(spacing:12) {
            HStack(spacing:13) {
                Button { if notes.began == nil { notes.record() } else { notes.stop() } } label: {
                    Image(systemName:notes.began == nil ? "record.circle":"stop.circle.fill").font(.system(size:39))
                        .foregroundStyle(Color(dock:0xff635c))
                }.buttonStyle(.plain).disabled(notes.asking)
                if let start = notes.began {
                    Text(start,style:.timer).font(.title2.monospacedDigit()).frame(width:75)
                    ProgressView(value:notes.level).tint(.red)
                } else {
                    Text(tr("Почати запис","Record a note")).font(.headline)
                }
                Spacer()
                if !notes.files.isEmpty { Button { NSWorkspace.shared.open(notes.folder) } label: { Image(systemName:"folder") } }
            }
            if let error = notes.error { Text(error).foregroundStyle(.orange).font(.caption) }
            Text(tr("Запис збережеться на Mac, коли закриєш вікно.","Closing this popover stops and saves your recording on this Mac."))
                .foregroundStyle(.secondary).font(.callout)
            ScrollView {
                LazyVStack {
                    ForEach(notes.files,id:\.self) { file in
                        Button { NSWorkspace.shared.open(file) } label: { DockFileCell(url:file) }
                            .onDrag { NSItemProvider(object:file as NSURL) }.buttonStyle(.plain)
                    }
                }
            }
        }.onAppear { notes.reload() }.onDisappear { notes.stop() }
    }
}

struct WidgetMediaFace: View {
    @ObservedObject var player:Player
    let widget:DockWidget
    let size: CGSize
    var unit:CGFloat { min(size.width,size.height) }
    var body:some View {
        let wide = size.width > unit*1.5
        let layout = wide ? AnyLayout(HStackLayout(spacing:6)):AnyLayout(VStackLayout(spacing:2))
        layout {
            if widget != .titleOnly {
                ZStack(alignment:.bottomTrailing) {
                    if let art = player.picture {
                        Image(nsImage:art).resizable().scaledToFill()
                            .frame(width:unit*0.88,height:unit*0.88)
                            .clipShape(RoundedRectangle(cornerRadius:unit*0.21))
                    } else {
                        Image(systemName:"music.note").font(.system(size:unit*0.43,weight:.bold))
                            .foregroundStyle(.white).frame(width:unit*0.88,height:unit*0.88)
                            .background(LinearGradient(colors:[Color(dock:0xb277fc),Color(dock:0xeb6e97),Color(dock:0xffb47a)],startPoint:.topLeading,endPoint:.bottomTrailing),
                                        in:RoundedRectangle(cornerRadius:unit*0.21))
                    }
                    if widget != .art {
                        Image(systemName:player.isPlaying ? "waveform":"pause.fill").font(.system(size:unit*0.2,weight:.bold))
                            .padding(3).background(.black.opacity(0.7),in:Circle()).foregroundStyle(.white)
                    }
                }
            }
            if widget != .art && (wide || widget == .titleOnly || size.height > unit*1.4) {
                VStack(alignment:.leading,spacing:2) {
                    Text(player.title.isEmpty ? tr("Музика","Music"):player.title)
                        .font(.system(size:unit*0.245,weight:.semibold))
                    if widget == .player || widget == .miniPlayer {
                        HStack(spacing:unit*0.14) {
                            Image(systemName:"backward.fill")
                            Image(systemName:player.isPlaying ? "pause.fill":"play.fill")
                            Image(systemName:"forward.fill")
                        }.font(.system(size:unit*0.23)).opacity(0.8)
                    } else {
                        Text(player.song?.artist.isEmpty == false ? player.song!.artist:player.dockSource)
                            .font(.system(size:unit*0.21)).opacity(0.7)
                    }
                }.lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
            }
        }
    }
}

struct WidgetOutputFace: View {
    @ObservedObject var sound: SoundOutputs
    @ObservedObject var audio: DockAudio
    let widget: DockWidget
    let unit: CGFloat
    var body:some View {
        let symbol = widget == .output ? sound.symbol:widget == .muteMic ? (audio.muted == true ? "mic.slash.fill":"mic.fill"):audio.output?.symbol ?? "speaker.fill"
        ZStack {
            if widget == .volume {
                WidgetRing(value:Double(audio.output?.percent ?? 0)/100,color:.mint,line:unit*0.074)
                    .frame(width:unit*0.91,height:unit*0.91)
            }
            Image(systemName:symbol).font(.system(size:unit*(widget == .volume ? 0.38:0.51),weight:.medium))
                .foregroundStyle(widget == .muteMic && audio.muted == true ? Color.red:Color.primary)
        }
    }
}

struct WidgetVolumeSlider: View {
    @ObservedObject var audio: DockAudio
    var body:some View {
        HStack(spacing:10) {
            Button(action:audio.silence) { Image(systemName:audio.output?.symbol ?? "speaker.slash").frame(width:20,height:22) }
                .buttonStyle(.plain).disabled(!audio.canMute).help(tr("Тиша","Mute"))
            Slider(value:Binding(get:{ audio.output?.share ?? 0 },set:audio.change),in:0...1)
                .disabled(!audio.canMove).accessibilityLabel(tr("Гучність","Volume"))
            Text(audio.output.map { "\($0.percent)%" } ?? "—").monospacedDigit().font(.caption).frame(width:39)
        }
    }
}

struct DockMusicPanel: View {
    @ObservedObject var player:Player
    @ObservedObject var audio:DockAudio
    let close:()->Void
    var body:some View {
        VStack(spacing:16) {
            HStack(spacing:14) {
                WidgetMediaFace(player:player,widget:.art,size:.init(width:88,height:88))
                VStack(alignment:.leading,spacing:4) {
                    Text(player.title.isEmpty ? tr("Немає відтворення","Nothing playing"):player.title).font(.system(size:17,weight:.bold,design:.rounded)).lineLimit(2)
                    Text(player.song?.artist ?? "").lineLimit(1).foregroundStyle(.secondary)
                    Text(player.dockSource).font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            if let song = player.song, song.length > 0 {
                TimelineView(.periodic(from:.now,by:player.isPlaying ? 1:3600)) { _ in
                    let duration = max(1,song.length)
                    VStack(spacing:3) {
                        Slider(value:Binding(get:{ min(duration,max(0,player.position)) },set:player.jump),in:0...duration)
                        HStack { Text(WorkClock.formatted(Int(max(0,player.position)))); Spacer(); Text(WorkClock.formatted(Int(duration))) }
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            HStack(spacing:22) {
                if player.dockLocal {
                    Button { player.dockShuffle.toggle() } label: { Image(systemName:"shuffle").opacity(player.dockShuffle ? 1:0.4) }
                }
                Button(action:player.previous) { Image(systemName:"backward.fill") }
                Button(action:player.toggle) {
                    Image(systemName:player.isPlaying ? "pause.fill":"play.fill").frame(width:44,height:44)
                        .background(.white,in:Circle()).foregroundStyle(.black)
                }
                Button(action:player.next) { Image(systemName:"forward.fill") }
                if player.dockLocal {
                    Button { player.dockRepeat.toggle() } label: { Image(systemName:"repeat.1").opacity(player.dockRepeat ? 1:0.4) }
                }
            }.font(.system(size:17)).buttonStyle(.plain)
            WidgetVolumeSlider(audio:audio)
            HStack {
                if !player.playing.isEmpty {
                    Menu(player.dockSource.isEmpty ? tr("Джерело","Source"):player.dockSource) {
                        ForEach(player.playing,id:\.self) { id in
                            Button(player.face(of:id).name) { player.choose(id) }
                        }
                    }.frame(maxWidth:175)
                }
                Spacer()
                Button(tr("Відкрити аудіо…","Open audio…")) { close(); player.pickLocal() }
            }
        }.onAppear { player.refresh() }
    }
}

struct DockSoundPanel: View {
    @ObservedObject var audio:DockAudio
    @ObservedObject var sound:SoundOutputs
    let widget:DockWidget
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            if widget == .muteMic || widget == .switches {
                DockAction(title:audio.muted == true ? tr("Увімкнути мікрофон","Unmute microphone"):tr("Вимкнути мікрофон","Mute microphone"),
                           symbol:audio.muted == true ? "mic.slash.fill":"mic.fill",
                           color:audio.muted == true ? .red:.white,action:audio.toggleMic)
                    .disabled(!audio.canSilence || audio.muted == nil)
                if !audio.canSilence || audio.muted == nil {
                    Text(tr("Пристрій не має апаратного перемикача мікрофона.","This input doesn’t expose a microphone mute control."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            WidgetVolumeSlider(audio:audio)
            if widget == .switches {
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:7) {
                    quick("Wi-Fi","wifi","com.apple.wifi-settings-extension")
                    quick("Bluetooth","wave.3.right","com.apple.BluetoothSettings")
                    quick(tr("Дисплей","Display"),"display","com.apple.Displays-Settings.extension")
                    quick(tr("Фокус","Focus"),"moon.fill","com.apple.Focus-Settings.extension")
                }
            }
            Text(tr("Вихід звуку","Audio output")).font(.headline)
            ScrollView {
                ForEach(sound.devices) { device in
                    DockAction(title:device.name,symbol:device.symbol,selected:device.id == sound.current) { sound.select(device) }
                }
            }
            Button(tr("Параметри звуку…","Sound Settings…")) { open("com.apple.Sound-Settings.extension") }.buttonStyle(.link)
        }.onAppear { sound.look() }
    }
    private func quick(_ name:String,_ symbol:String,_ destination:String) -> some View {
        DockAction(title:name,symbol:symbol) { open(destination) }
    }
    private func open(_ pane:String) {
        if let url = URL(string:"x-apple.systempreferences:"+pane) { NSWorkspace.shared.open(url) }
    }
}
