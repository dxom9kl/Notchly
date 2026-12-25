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
        attach(raw,to:song)
    }
    func attach(_ raw: String, to song:Song) {
        sheetError = false
        let lrc = Lyrics(lrc:raw)
        let words = lrc.isTimed ? lrc:Lyrics(plain:raw)
        guard !words.lines.isEmpty else { sheetError = true; return }
        if sheets[song] == nil, sheets.count >= 8, let key = sheets.keys.first { sheets.removeValue(forKey:key) }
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
    private var awake:NSObjectProtocol?
    var folder: URL {
        let base = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first!
        return base.appendingPathComponent((Bundle.main.bundleIdentifier ?? "Notchly")+"/Voice Notes",isDirectory:true)
    }
    @Published private(set) var handoff = false
    @Published private(set) var destination = UserDefaults.standard.url(forKey:"voice.folder")
    @Published private(set) var recovered: URL?
    private var refresh: Task<Void,Never>?
    private var library:VoiceLibrary { VoiceLibrary(local:folder,destination:destination) }
    func chooseFolder(reset:Bool = false) {
        guard began == nil,!asking,!handoff else { return }
        if reset {
            destination = nil
            UserDefaults.standard.removeObject(forKey:"voice.folder")
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = tr("Вибрати","Choose","Выбрать")
        guard panel.runModal() == .OK,let url = panel.url else { return }
        destination = url
        UserDefaults.standard.set(url,forKey:"voice.folder")
    }
    func reload() {
        refresh?.cancel()
        let history = (UserDefaults.standard.stringArray(forKey:"voice.last") ?? []).prefix(200)
            .map { URL(fileURLWithPath:$0,isDirectory:false) }
        refresh = Task { [weak self,library] in
            let list = await Task.detached(priority:.utility) { library.list(history:history) }.value
            guard !Task.isCancelled else { return }
            self?.files = list
        }
    }
    func record() {
        guard began == nil,!asking,!handoff else { return }
        let ticket = UUID()
        error = nil; asking = true; pending = ticket
        Task { [self] in
            let ok = await AVCaptureDevice.requestAccess(for:.audio)
            guard pending == ticket else { return }
            asking = false; pending = nil
            guard ok else { error = tr("Надай доступ до мікрофона у системних параметрах.","Allow microphone access in System Settings."); return }
            do {
                let url = try library.newRecording()
                let audio = try AVAudioRecorder(url:url,settings:[AVFormatIDKey:kAudioFormatMPEG4AAC,AVSampleRateKey:44100,
                                                                  AVNumberOfChannelsKey:1,AVEncoderAudioQualityKey:AVAudioQuality.high.rawValue])
                audio.isMeteringEnabled = true
                guard audio.record() else { self.error = tr("Запис недоступний.","Recording is unavailable."); return }
                recorder = audio; began = Date()
                // The Dock closes its cards when the display turns off, and that would end the recording.
                awake = ProcessInfo.processInfo.beginActivity(options:[.userInitiated,.idleDisplaySleepDisabled],reason:"Voice memo")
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
        guard let take = recorder else { return }
        if let awake { ProcessInfo.processInfo.endActivity(awake);self.awake = nil }
        meter?.cancel();meter = nil
        take.stop()
        recorder = nil; began = nil; level = 0; handoff = true
        let url = take.url
        Task { [self,library] in
            let result = await Task.detached(priority:.utility) { library.finish(url) }.value
            let defaults = UserDefaults.standard
            let previous = defaults.stringArray(forKey:"voice.last") ?? []
            defaults.set([result.url.path]+previous.filter { $0 != result.url.path }.prefix(199),forKey:"voice.last")
            recovered = result.recovered ? result.url:nil
            handoff = false
            reload()
        }
    }
}

struct VoiceNotesPanel: View {
    @ObservedObject var notes: VoiceNotes
    @ObservedObject var shelf:Shelf
    var body: some View {
        VStack(spacing:12) {
            HStack(spacing:13) {
                Button { if notes.began == nil { notes.record() } else { notes.stop() } } label: {
                    Image(systemName:notes.began == nil ? "record.circle":"stop.circle.fill").font(.system(size:39))
                        .foregroundStyle(Color(dock:0xff635c))
                }.buttonStyle(.plain).disabled(notes.asking || notes.handoff)
                if let start = notes.began {
                    Text(start,style:.timer).font(.title2.monospacedDigit()).frame(width:75)
                    ProgressView(value:notes.level).tint(.red)
                } else {
                    Text(tr("Почати запис","Record a note")).font(.headline)
                }
                Spacer()
                if notes.handoff { ProgressView().controlSize(.small) }
                Menu {
                    Button(tr("Вибрати папку…","Choose folder…","Выбрать папку…")) { notes.chooseFolder() }
                    Button(tr("На цьому Mac","On this Mac","На этом Mac")) { notes.chooseFolder(reset:true) }
                    Button(tr("Показати у Finder","Reveal in Finder")) {
                        NSWorkspace.shared.open(notes.destination ?? notes.folder)
                    }
                } label: {
                    Label(notes.destination?.lastPathComponent ?? tr("На Mac","On Mac","На Mac"),systemImage:"folder")
                        .lineLimit(1).truncationMode(.middle)
                }.fixedSize(horizontal:false,vertical:true).frame(maxWidth:137)
                    .disabled(notes.handoff || notes.began != nil || notes.asking)
            }
            if let file = notes.recovered {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([file])
                } label: {
                    Label(tr("Папка недоступна. Показати копію на Mac","Folder unavailable. Show local copy","Папка недоступна. Показать копию на Mac"),systemImage:"externaldrive.badge.exclamationmark")
                        .font(.callout).foregroundStyle(.orange)
                }.buttonStyle(.plain)
            }
            if let error = notes.error { Text(error).foregroundStyle(.orange).font(.caption) }
            Text(tr("Коли закриєш вікно, запис зупиниться і збережеться.","Closing this popover stops and saves the recording.","Если закрыть панель, запись остановится и сохранится."))
                .foregroundStyle(.secondary).font(.callout)
            ScrollView {
                LazyVStack {
                    ForEach(notes.files,id:\.self) { file in
                        HStack {
                            Button { NSWorkspace.shared.open(file) } label: { DockFileCell(url:file) }
                                .onDrag { NSItemProvider(object:file as NSURL) }
                            Button { shelf.add([file]) } label: {
                                Image(systemName:shelf.items.contains(file) ? "checkmark.circle.fill":"tray.and.arrow.down")
                            }.help(tr("На полицю","Add to Shelf","На полку"))
                            Button { NSWorkspace.shared.activateFileViewerSelecting([file]) } label: {
                                Image(systemName:"magnifyingglass")
                            }.help(tr("Показати у Finder","Reveal in Finder"))
                        }.buttonStyle(.plain)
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

/// Portrait tiles put transport glyphs in a vertical rail. Share the same
/// centres between rendering and hit testing, including magnified tiles.
struct MediaKeyLayout {
    let size: CGSize
    let three: Bool
    var keyWidth:CGFloat { size.width * 0.86 }
    var previous:CGPoint { CGPoint(x:size.width/2,y:play.y-size.width*0.52) }
    var play:CGPoint { CGPoint(x:size.width/2,y:size.height-size.width*(three ? 0.87:0.34)) }
    var next:CGPoint { CGPoint(x:size.width/2,y:play.y+size.width*0.52) }
}

struct WidgetMediaFace: View {
    @ObservedObject var player: Player
    @ObservedObject var audio: DockAudio
    let widget:DockWidget
    let size: CGSize
    var unit:CGFloat { min(size.width,size.height) }
    private var keys:Bool { widget == .player || widget == .miniPlayer }
    private var title:String { player.title.isEmpty ? tr("Музика","Music","Музыка"):player.title }
    private var play:String { player.isPlaying ? "pause.fill":"play.fill" }
    private var album: some View {
        WidgetAlbum(image:player.picture,side:unit*0.82)
            .overlay(alignment:.bottomTrailing) {
                if let image = player.dockBadge {
                    Image(nsImage:image).resizable().scaledToFit().frame(width:unit*0.31,height:unit*0.31)
                        .padding(unit*0.02).background(.thinMaterial,in:.rect(cornerRadius:unit*0.09))
                        .offset(x:unit*0.06,y:unit*0.06)
                }
            }
    }
    @ViewBuilder private var secondary:some View {
        if player.dockMusic.line, let song = player.song, let words = audio.sheets[song], words.isTimed {
            DockCaption(player:player,lyrics:words)
        } else { Text(verbatim:player.dockFallback) }
    }
    var body:some View {
        if widget == .art { album }
        else if size.height > size.width {
            let layout = MediaKeyLayout(size:size,three:keys)
            ZStack(alignment:.top) {
                VStack(spacing:unit*0.09) {
                    if widget != .titleOnly { album }
                    Text(verbatim:title).font(.system(size:unit*0.21,weight:.semibold))
                        .lineLimit(keys ? 1:4)
                    if !keys {
                        secondary.font(.system(size:unit*0.19)).opacity(0.69).lineLimit(widget == .titleOnly ? 7:2)
                    }
                }.padding(.top,unit*0.09).padding(.horizontal,unit*0.05)
                    .multilineTextAlignment(.center)
                if keys {
                    Image(systemName:"backward.fill").position(layout.previous)
                    Image(systemName:"forward.fill").position(layout.next)
                }
                if keys || widget == .track { Image(systemName:play).position(layout.play) }
            }.font(.system(size:unit*0.26)).frame(width:size.width,height:size.height)
        } else {
            HStack(spacing:unit*0.15) {
                if widget != .titleOnly { album }
                VStack(alignment:.leading,spacing:unit*0.04) {
                    Text(verbatim:title).font(.system(size:unit*0.23,weight:.semibold))
                    if keys {
                        HStack(spacing:0) {
                            Image(systemName:"backward.fill").frame(width:unit*0.56)
                            Image(systemName:play).frame(width:unit*0.56)
                            Image(systemName:"forward.fill").frame(width:unit*0.56)
                        }.frame(height:unit*0.4).font(.system(size:unit*0.24)).opacity(0.88)
                    } else { secondary.font(.system(size:unit*0.21)).opacity(0.69) }
                }.lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                if widget == .track {
                    Image(systemName:play)
                        .font(.system(size:unit*0.24,weight:.semibold)).frame(width:unit*0.45)
                }
            }.padding(.horizontal,unit*0.10)
        }
    }
}

private struct DockCaption: View {
    @ObservedObject var player:Player
    let lyrics:Lyrics
    var body:some View {
        TimelineView(.periodic(from:.now,by:player.isPlaying ? 0.25:3600)) { _ in
            Text(verbatim:lyrics.caption(at:player.position,fallback:player.dockFallback))
        }
    }
}

struct WidgetOutputFace: View {
    @ObservedObject var sound: SoundOutputs
    @ObservedObject var audio: DockAudio
    let widget: DockWidget
    let unit: CGFloat
    var width:CGFloat = 0
    var body:some View {
        let symbol = widget == .output ? sound.symbol:widget == .muteMic ? (audio.muted == true ? "mic.slash.fill":"mic.fill"):audio.output?.symbol ?? "speaker.fill"
        HStack(spacing:unit*0.14) {
            ZStack {
                if widget == .volume {
                    WidgetRing(value:Double(audio.output?.percent ?? 0)/100,color:.mint,line:unit*0.074)
                        .frame(width:unit*0.91,height:unit*0.91)
                }
                Image(systemName:symbol).font(.system(size:unit*(widget == .volume ? 0.38:widget == .output && width > unit*1.77 ? 0.42:0.51),weight:.medium))
                    .foregroundStyle(widget == .muteMic && audio.muted == true ? Color.red:Color.primary)
            }
            if widget == .output,width > unit*1.77,let name = sound.devices.first(where:{ $0.id == sound.current })?.name {
                Text(verbatim:name).font(.system(size:unit*0.24,weight:.semibold)).lineLimit(2).minimumScaleFactor(0.8)
            }
        }.padding(.horizontal,widget == .output ? unit*0.1:0)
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
    /// Where the finger is on the time line.
    @State private var scrub:Double?
    @State private var details = false
    @Environment(\.accessibilityReduceMotion) private var still
    private var title:String { player.title.isEmpty ? tr("Немає відтворення","Nothing playing","Сейчас тихо"):player.title }

    @State private var order: PlaybackOrder?
    @State private var pending = false
    @State private var orderSource: String?
    @State private var failed = false
    private var sheet: Lyrics? { player.song.flatMap { audio.sheets[$0] } }
    var body:some View {
        GeometryReader { proxy in
            Group {
                if !details, let sheet, player.dockMusic.words == .beside, proxy.size.width > 505 {
                    HStack(spacing:17) {
                        VStack(spacing:14) { now; controls }.frame(width:260)
                        Divider()
                        lines(sheet,full:true)
                    }
                } else if !details, let sheet, player.dockMusic.words == .alone {
                    VStack(alignment:.leading,spacing:12) {
                        HStack {
                            WidgetAlbum(image:player.picture,side:29)
                            Text(title).font(.headline).lineLimit(1)
                            Spacer()
                            transport(player.isPlaying ? "pause.fill":"play.fill",player.isPlaying ? tr("Пауза","Pause"):tr("Відтворити","Play"),player.toggle)
                            more
                        }
                        lines(sheet,full:true)
                    }
                } else {
                    VStack(alignment:.leading,spacing:14) {
                        now
                        if !details, let sheet {
                            lines(sheet,full:proxy.size.height > 255)
                        } else { controls }
                    }
                }
            }.frame(width:max(0,proxy.size.width-34),height:max(0,proxy.size.height-30))
                .padding(.horizontal,17).padding(.vertical,15)
        }
        .animation(still ? nil:.easeInOut(duration:0.2),value:details)
        .task(id:player.dockClient) {
            order = nil;orderSource = nil;pending = false
            guard let id = player.dockClient else { return }
            let current = await player.readOrder(for:id)
            if !Task.isCancelled, player.dockClient == id { order = current; orderSource = id }
        }
        .alert(tr("Не вдалося змінити чергу","Couldn’t change playback order","Не удалось изменить порядок"),isPresented:$failed) {
            Button("OK") {}
        }
        .alert(tr("Не вдалося прочитати текст","Couldn’t load the lyrics","Не удалось прочитать текст"),isPresented:$audio.sheetError) {
            Button("OK") {}
        } message: { Text(tr("Вибери UTF-8 файл .lrc або .txt до 1 МБ.","Choose a UTF-8 .lrc or .txt file smaller than 1 MB.","Выбери файл .lrc или .txt в UTF-8 меньше 1 МБ.")) }
    }

    private func lines(_ sheet:Lyrics, full:Bool) -> some View {
        DockLyricLines(player:player,lyrics:sheet,full:full)
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).clipped()
    }
    private func change(_ next: PlaybackOrder.Change) {
        guard !pending, let id = orderSource, id == player.dockClient, order?.accepts(next) == true else { return }
        pending = true
        Task { @MainActor in
            let value = await player.readOrder(for:id,changing:next)
            guard id == orderSource, player.dockClient == id else { return }
            pending = false
            switch next {
            case .shuffle(let enabled): failed = value?.shuffle != enabled
            case .loop(let loop): failed = value?.loop != loop
            }
            order = value ?? order
        }
    }
    private var now:some View {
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
                Group {
                    if details,player.dockMusic.line,let sheet,sheet.isTimed { DockCaption(player:player,lyrics:sheet) }
                    else { Text(verbatim:player.dockFallback) }
                }
                    .font(.system(size:13)).lineLimit(1).foregroundStyle(.secondary)
                Spacer(minLength:3)
                HStack(spacing:16) {
                    transport("backward.fill",tr("Назад","Previous","Назад"),player.previous)
                    transport(player.isPlaying ? "pause.fill":"play.fill",player.isPlaying ? tr("Пауза","Pause","Пауза"):tr("Відтворити","Play","Играть"),player.toggle)
                    transport("forward.fill",tr("Далі","Next","Далее"),player.next)
                }.buttonStyle(.plain)
            }.padding(.vertical,3)
        }.frame(height:84)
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
            if let order,orderSource == player.dockClient {
                if let active = order.shuffle {
                    Toggle(tr("Перемішати","Shuffle","Перемешать"),isOn:Binding(get:{ active },set:{ change(.shuffle($0)) }))
                        .disabled(pending)
                }
                if let current = order.loop {
                    Picker(tr("Повторити","Repeat","Повторить"),selection:Binding(get:{ current },set:{ change(.loop($0)) })) {
                        ForEach(order.supported,id:\.self) { mode in
                            switch mode {
                            case .off: Text(tr("Вимкнено","Off","Выключен")).tag(mode)
                            case .all: Text(tr("Уся черга","Queue","Вся очередь")).tag(mode)
                            case .one: Text(tr("Один трек","One track","Один трек")).tag(mode)
                            }
                        }
                    }.disabled(pending)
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
                    let duration = max(1,song.length),place = min(duration,max(0,scrub ?? player.position))
                    VStack(spacing:0) {
                        // Players get one command at the end, not one for every movement of the mouse.
                        Slider(value:Binding(get:{ place },set:{ scrub = $0 }),in:0...duration) { editing in
                            if !editing,let goal = scrub { scrub = nil;player.jump(to:goal) }
                        }
                            .controlSize(.small).tint(.primary)
                        HStack { Text(WorkClock.formatted(Int(place))); Spacer(); Text(WorkClock.formatted(Int(duration))) }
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
    let full:Bool
    @Environment(\.accessibilityReduceMotion) private var still
    var body:some View {
        if lyrics.isTimed {
            TimelineView(.periodic(from:.now,by:player.isPlaying ? 0.25:3600)) { _ in
                let active = lyrics.index(at:player.position) ?? -1
                VStack(alignment:.leading,spacing:5) {
                    ForEach(lyrics.lines.dropFirst(max(0,active-(full ? 1:0))).prefix(full ? 7:3)) { line in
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
    let store:DockStore
    let commands:DockShortcuts
    let widget:DockWidget
    @State private var applications = false
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            if widget == .muteMic || widget == .switches {
                DockAction(title:audio.muted == true ? tr("Увімкнути мікрофон","Unmute microphone"):tr("Вимкнути мікрофон","Mute microphone"),
                           symbol:audio.muted == true ? "mic.slash.fill":"mic.fill",
                           color:audio.muted == true ? .red:nil,action:audio.toggleMic)
                    .disabled(!audio.canSilence || audio.muted == nil)
                if !audio.canSilence || audio.muted == nil {
                    Text(tr("Пристрій не має апаратного перемикача мікрофона.","This input doesn’t expose a microphone mute control."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            WidgetVolumeSlider(audio:audio)
            if !audio.canMove {
                Text(tr("Змінюй гучність на пристрої.","Use the volume controls on the output device.","Регулируй громкость на самом устройстве."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if widget == .switches {
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:7) {
                    quick("Wi-Fi","wifi","com.apple.wifi-settings-extension")
                    quick("Bluetooth","wave.3.right","com.apple.BluetoothSettings")
                    quick(tr("Дисплей","Display"),"display","com.apple.Displays-Settings.extension")
                    quick(tr("Фокус","Focus"),"moon.fill","com.apple.Focus-Settings.extension")
                }
                DockQuick(store:store,commands:commands)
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
