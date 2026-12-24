import AppKit
import SwiftUI
import CoreAudio
import AVFoundation
import UniformTypeIdentifiers

@MainActor
final class DockAudio: ObservableObject {
    let mix = MixerDesk()
    @Published private(set) var output: VolumeLevel?
    @Published private(set) var muted: Bool?
    @Published private(set) var canMove = false
    @Published private(set) var canMute = false
    @Published private(set) var canSilence = false
    private weak var controller: Volume?
    private var input: AudioObjectID?
    private var watch: Task<Void,Never>?
    private var last: Set<DockWidget> = []
    @Published private(set) var sheets: [Song:Lyrics] = [:]
    @Published var sheetError = false

    /// Lyrics are supplied locally by the listener. Do not send metadata to
    /// a search service simply because a tile was opened or hovered.
    func attach(_ song:Song) {
        let panel = NSOpenPanel()
        panel.title = tr("Додати текст","Attach lyrics","Добавить текст")
        panel.allowedContentTypes = [.plainText,UTType(filenameExtension:"lrc") ?? .text]
        guard panel.runModal() == .OK,let url = panel.url else { return }
        guard let size = try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size < 1_048_576,
              let raw = try? String(contentsOf:url,encoding:.utf8) else { sheetError = true; return }
        let lrc = Lyrics(lrc:raw)
        let words = lrc.isTimed ? lrc:Lyrics(plain:raw)
        guard !words.lines.isEmpty else { sheetError = true; return }
        if sheets.count >= 8, let key = sheets.keys.first { sheets.removeValue(forKey:key) }
        sheets[song] = words
    }
    func forget(_ song:Song) { sheets.removeValue(forKey:song) }

    func use(_ ids:Set<DockWidget>,volume:Volume) {
        controller = volume
        let active = ids.intersection([.output,.volume,.player,.miniPlayer,.track,.titleOnly,.art,.switches,.muteMic,.voice])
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

struct WidgetAlbum:View {
    let image:NSImage?
    let side:CGFloat
    var body:some View {
        Image(nsImage:image ?? Hamster.record).resizable().interpolation(.high)
            .aspectRatio(contentMode:image == nil ? .fit:.fill)
            .frame(width:side,height:side)
            .background(.primary.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius:side*0.19,style:.continuous))
    }
}

struct WidgetMediaFace: View {
    @ObservedObject var player:Player
    let widget:DockWidget
    let size: CGSize
    var unit:CGFloat { min(size.width,size.height) }
    var body:some View {
        let wide = size.width > unit*1.5
        let layout = wide ? AnyLayout(HStackLayout(spacing:unit*0.15)):AnyLayout(VStackLayout(spacing:unit*0.09))
        layout {
            if widget != .titleOnly {
                WidgetAlbum(image:player.picture,side:unit*0.82)
            }
            if widget != .art && (wide || widget == .titleOnly || size.height > unit*1.4) {
                VStack(alignment:wide ? .leading:.center,spacing:unit*0.04) {
                    Text(player.title.isEmpty ? tr("Музика","Music","Музыка"):player.title)
                        .font(.system(size:unit*0.23,weight:.semibold))
                    if widget == .player || widget == .miniPlayer {
                        HStack(spacing:0) {
                            Image(systemName:"backward.fill").frame(width:unit*0.56)
                            Image(systemName:player.isPlaying ? "pause.fill":"play.fill").frame(width:unit*0.56)
                            Image(systemName:"forward.fill").frame(width:unit*0.56)
                        }.frame(height:unit*0.4).font(.system(size:unit*0.24)).opacity(0.88)
                    } else {
                        Text(player.song?.artist.isEmpty == false ? player.song?.artist ?? "":player.dockSource.isEmpty ? "Notchly":player.dockSource)
                            .font(.system(size:unit*0.21)).opacity(0.65)
                    }
                }.lineLimit(wide ? 1:2).frame(maxWidth:.infinity,alignment:wide ? .leading:.center)
                if widget == .track && wide {
                    Image(systemName:player.isPlaying ? "pause.fill":"play.fill")
                        .font(.system(size:unit*0.24,weight:.semibold)).frame(width:unit*0.45)
                }
            }
        }.padding(wide ? .horizontal:.vertical,unit*0.10)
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
    @State private var details = false
    @Environment(\.accessibilityReduceMotion) private var still
    private var title:String { player.title.isEmpty ? tr("Немає відтворення","Nothing playing","Сейчас тихо"):player.title }

    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(alignment:.top,spacing:13) {
                Button { details.toggle() } label: {
                    WidgetAlbum(image:player.picture,side:84)
                }.buttonStyle(.plain).help(tr("Джерело і гучність","Source and volume","Источник и громкость"))
                VStack(alignment:.leading,spacing:3) {
                    HStack(spacing:3) {
                        Text(title).lineLimit(1).font(.system(size:15,weight:.semibold))
                        Spacer(minLength:0)
                        more
                    }
                    Text(player.song?.artist.isEmpty == false ? player.song?.artist ?? "":player.dockSource.isEmpty ? "Notchly":player.dockSource)
                        .font(.system(size:13)).lineLimit(1).foregroundStyle(.secondary)
                    Spacer(minLength:3)
                    HStack(spacing:16) {
                        transport("backward.fill",tr("Назад","Previous","Назад"),player.previous)
                        transport(player.isPlaying ? "pause.fill":"play.fill",player.isPlaying ? tr("Пауза","Pause","Пауза"):tr("Відтворити","Play","Играть"),player.toggle)
                        transport("forward.fill",tr("Далі","Next","Далее"),player.next)
                    }.buttonStyle(.plain)
                }.padding(.vertical,3)
            }.frame(height:84)
            if !details,let song = player.song,let sheet = audio.sheets[song] {
                DockLyricLines(player:player,lyrics:sheet)
            } else {
                controls
            }
        }.padding(.horizontal,17).padding(.vertical,15)
            .animation(still ? nil:.easeInOut(duration:0.2),value:details)
            .alert(tr("Не вдалося прочитати текст","Couldn’t load the lyrics","Не удалось прочитать текст"),isPresented:$audio.sheetError) {
                Button("OK") {}
            } message: { Text(tr("Вибери UTF-8 файл .lrc або .txt до 1 МБ.","Choose a UTF-8 .lrc or .txt file smaller than 1 MB.","Выбери файл .lrc или .txt в UTF-8 меньше 1 МБ.")) }
    }
    private func transport(_ name:String,_ label:String,_ action:@escaping()->Void) -> some View {
        Button(action:action) { Image(systemName:name).font(.system(size:17,weight:.semibold)).frame(width:28,height:25).contentShape(Rectangle()) }
            .accessibilityLabel(label).help(label)
    }
    private var more:some View {
        Menu {
            Button(tr("Відкрити аудіо…","Open audio…","Открыть аудио…")) { close(); player.pickLocal() }
            if let song = player.song {
                Button(tr("Додати текст…","Attach lyrics…","Добавить текст…")) { audio.attach(song); details = false }
                if audio.sheets[song] != nil {
                    Button(details ? tr("Текст","Lyrics","Текст песни"):tr("Гучність","Volume","Громкость")) { details.toggle() }
                    Button(tr("Від’єднати текст","Detach lyrics","Убрать текст")) { audio.forget(song) }
                }
            }
            if player.dockLocal {
                Divider()
                Toggle(tr("Перемішати","Shuffle","Перемешать"),isOn:$player.dockShuffle)
                Toggle(tr("Повторити","Repeat","Повторить"),isOn:$player.dockRepeat)
            }
            if !player.playing.isEmpty {
                Divider()
                ForEach(player.playing,id:\.self) { id in Button(player.face(of:id).name) { player.choose(id) } }
            }
        } label: { Image(systemName:"ellipsis").frame(width:20,height:20).foregroundStyle(.secondary) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(tr("Параметри","Options","Параметры"))
    }
    private var controls:some View {
        VStack(spacing:9) {
            if let song = player.song, song.length > 0 {
                TimelineView(.periodic(from:.now,by:player.isPlaying ? 1:3600)) { _ in
                    let duration = max(1,song.length)
                    VStack(spacing:0) {
                        Slider(value:Binding(get:{ min(duration,max(0,player.position)) },set:player.jump),in:0...duration)
                            .controlSize(.small).tint(.primary)
                        HStack { Text(WorkClock.formatted(Int(max(0,player.position)))); Spacer(); Text(WorkClock.formatted(Int(duration))) }
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            } else {
                Button { close(); player.pickLocal() } label: {
                    Label(tr("Відкрити аудіо…","Open audio…","Открыть аудио…"),systemImage:"folder")
                        .font(.system(size:13,weight:.semibold)).frame(maxWidth:.infinity).frame(height:34)
                        .background(.primary.opacity(0.09),in:Capsule())
                }.buttonStyle(.plain)
            }
            WidgetVolumeSlider(audio:audio).controlSize(.small)
        }.frame(maxHeight:.infinity)
    }
}

private struct DockLyricLines:View {
    @ObservedObject var player:Player
    let lyrics:Lyrics
    @Environment(\.accessibilityReduceMotion) private var still
    var body:some View {
        if lyrics.isTimed {
            TimelineView(.periodic(from:.now,by:player.isPlaying ? 0.25:3600)) { _ in
                let active = lyrics.index(at:player.position+0.12) ?? 0
                VStack(alignment:.leading,spacing:5) {
                    ForEach(lyrics.lines.dropFirst(active).prefix(3)) { line in
                        Button { if let seconds = line.time { player.jump(to:seconds) } } label: {
                            Text(line.text.isEmpty ? "•••":line.text)
                                .font(.system(size:line.id == active ? 16:13.5,weight:.semibold))
                                .opacity(line.id == active ? 1:line.id == active+1 ? 0.48:0.25)
                                .lineLimit(line.id == active ? 2:1)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth:.infinity,minHeight:line.id == active ? 39:16,alignment:.topLeading)
                        }.buttonStyle(.plain).transition(.opacity)
                    }
                }.animation(still ? nil:.easeOut(duration:0.22),value:active).frame(maxHeight:.infinity,alignment:.top)
            }
        } else {
            ScrollView {
                LazyVStack(alignment:.leading,spacing:6) {
                    ForEach(lyrics.lines) { Text($0.text).font(.system(size:14,weight:.medium)) }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
        }
    }
}

struct DockSoundPanel: View {
    @ObservedObject var audio:DockAudio
    @ObservedObject var sound:SoundOutputs
    let widget:DockWidget
    @State private var applications = false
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
            if widget == .volume || widget == .output {
                Picker("",selection:$applications) {
                    Text(tr("Вихід звуку","Audio output","Выход звука")).tag(false)
                    Text(tr("Програми","Applications","Приложения")).tag(true)
                }.labelsHidden().pickerStyle(.segmented)
            } else { Text(tr("Вихід звуку","Audio output","Выход звука")).font(.headline) }
            if applications {
                MixerPanel(desk:audio.mix)
            } else {
                outputs
            }
        }.onAppear { sound.look() }
    }
    private var outputs:some View {
        Group {
            ScrollView {
                ForEach(sound.devices) { device in
                    DockAction(title:device.name,symbol:device.symbol,selected:device.id == sound.current) { sound.select(device) }
                }
            }
            Button(tr("Параметри звуку…","Sound Settings…")) { open("com.apple.Sound-Settings.extension") }.buttonStyle(.link)
        }
    }
    private func quick(_ name:String,_ symbol:String,_ destination:String) -> some View {
        DockAction(title:name,symbol:symbol) { open(destination) }
    }
    private func open(_ pane:String) {
        if let url = URL(string:"x-apple.systempreferences:"+pane) { NSWorkspace.shared.open(url) }
    }
}
