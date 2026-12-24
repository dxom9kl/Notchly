import SwiftUI
import AppKit

enum FilmPane:String,CaseIterable,Identifiable {
    case clip,look,pointer,camera,audio,captions
    var id:Self { self }
    var icon:String {
        switch self {
        case .clip:"slider.horizontal.3"
        case .look:"rectangle.inset.filled"
        case .pointer:"cursorarrow.rays"
        case .camera:"video"
        case .audio:"waveform"
        case .captions:"captions.bubble"
        }
    }
    var title:String {
        switch self {
        case .clip:tr("Властивості","Properties","Свойства")
        case .look:tr("Оформлення","Frame","Оформление")
        case .pointer:tr("Вказівник","Pointer","Указатель")
        case .camera:tr("Камера","Camera","Камера")
        case .audio:tr("Звук","Audio","Звук")
        case .captions:tr("Субтитри","Captions","Субтитры")
        }
    }
}

/// Edits are value snapshots. Long-running tasks retain a particular revision,
/// so exporting cannot quietly switch to different footage or an edited mask.
@MainActor
final class FilmDocument:ObservableObject {
    let original:FilmOpened
    let transport:FilmTransport
    let delivery:FilmDelivery
    @Published private(set) var history:FilmHistory
    @Published private(set) var profile:FilmExport
    @Published private(set) var dirty = false
    @Published var pane:FilmPane?
    @Published var selected:UUID?
    @Published private(set) var cropping = false
    @Published var scale:CGFloat = 1
    @Published var showWave = true
    @Published var message:String?
    @Published var messageError = false
    @Published var progress:Double?
    @Published var processing:String?
    @Published var exportURL:URL?
    @Published var recognizing = false
    @Published var speechLanguage = Locale.current.identifier
    var presentDialog:(NSSavePanel,@escaping (URL)->Void)->Void = { panel,done in
        if panel.runModal() == .OK,let url = panel.url { done(url) }
    }
    var workID = UUID()
    var shareFile:(URL)->Void = { _ in }
    var cancelWork:()->Void = {}
    var job:Task<Void,Never>?
    var speechJob:Task<Void,Never>?
    var lastExportRevision = -1
    var saveRevision = -1
    var privateDestination:URL?
    private(set) var revision:Int
    private var autosave:Task<Void,Never>?
    private var messageTask:Task<Void,Never>?
    private var gestureTimer:Task<Void,Never>?

    init(_ opened:FilmOpened,delivery:FilmDelivery,revision:Int) {
        self.delivery = delivery;self.revision = revision
        original = opened
        var next = opened.project.export
        if opened.fresh,let data = delivery.center.defaults.data(forKey:"studio.film.export"),
           let last = try? JSONDecoder().decode(FilmExport.self,from:data),last.valid {
            next.quality = last.quality;next.gifFPS = last.gifFPS
            if !opened.source.isGIF { next.format = last.format }
            if CGFloat(last.longSide) < max(opened.source.size.width,opened.source.size.height) { next.longSide = last.longSide }
        }
        profile = next
        history = FilmHistory(opened.project.edit,duration:opened.source.duration)
        transport = FilmTransport(opened)
        transport.report = { [weak self] in self?.note($0,error:true) }
    }
    var busy:Bool { job != nil || recognizing }
    var source:FilmSource { original.source }
    var duration:Double { source.duration }
    var signals:FilmSignals { original.project.signals }
    var edit:FilmEdit { history.value }
    var focus:FilmBlock? { selected.flatMap { id in edit.blocks.first { $0.id == id } } }
    var current:FilmOpened {
        var out = original
        out.project.edit = history.value;out.project.export = profile
        return out
    }
    var size:CGSize { profile.output(source.size,edit) }
    var sides:[Int] {
        let s = profile.unscaled(source.size,edit)
        return FilmExport.sides.filter { CGFloat($0) < max(s.width,s.height) }
    }
    var filename:String { (original.file ?? source.url).deletingPathExtension().lastPathComponent }
    var snap:Double { min(duration,1/max(1,source.fps)) }
    var step:Double { min(duration,max(0.01,snap)) }
    var pending:Bool { dirty || busy }

    func begin() {
        transport.begin()
        if original.missingCamera {
            note(tr("Відео з камери не знайдено.","Camera file is missing.","Файл камеры не найден."),error:true)
        }
    }
    func note(_ text:String,error:Bool = false) {
        messageTask?.cancel();message = text;messageError = error
        if !error {
            messageTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for:.seconds(3)) } catch { return }
                self?.message = nil
            }
        }
    }
    func choose(_ next:FilmPane?) {
        if cropping { cropMode(false) }
        pane = pane == next ? nil:next
    }
    func cropMode(_ enabled:Bool) {
        guard enabled != cropping else { return }
        cropping = enabled
        if enabled { pane = .clip;selected = nil }
        transport.update(edit,original:enabled)
    }
    func configure(_ change:(inout FilmExport)->Void) {
        var next = profile;change(&next)
        guard next.valid,next != profile,!busy else { return }
        if next.format != profile.format { privateDestination = nil }
        profile = next
        delivery.center.defaults.set(try? JSONEncoder().encode(next),forKey:"studio.film.export")
        changed(refresh:false)
    }
    @discardableResult func alter(_ group:String? = nil,_ body:(inout FilmEdit)->Void) -> Bool {
        guard !busy else { return false }
        var next = edit;body(&next)
        guard history.put(next,group:group) else { return false }
        gestureTimer?.cancel()
        if group != nil {
            gestureTimer = Task { @MainActor [weak self] in
                do { try await Task.sleep(for:.milliseconds(440)) } catch { return }
                self?.history.endGesture()
            }
        }
        changed()
        return true
    }
    func undo(_ forward:Bool = false) {
        if busy { return }
        if forward { guard history.canRedo else { return };history.redo() }
        else { guard history.canUndo else { return };history.undo() }
        changed()
    }
    func apply(_ style:WritableKeyPath<FilmStyle,Bool>) { alter { $0.style[keyPath:style].toggle() } }

    func modify(_ id:UUID,group:String? = nil,_ set:(inout FilmBlock)->Void) {
        alter(group) { edit in
            if let n = edit.blocks.firstIndex(where:{ $0.id == id }) { set(&edit.blocks[n]) }
        }
    }
    func block<T>(_ item:FilmBlock,_ key:WritableKeyPath<FilmBlock,T>) -> Binding<T> {
        Binding(get:{ self.edit.blocks.first(where:{ $0.id == item.id })?[keyPath:key] ?? item[keyPath:key] },
                set:{ next in self.modify(item.id,group:item.id.uuidString+String(describing:key)) { $0[keyPath:key] = next } })
    }
    func style<T>(_ key:WritableKeyPath<FilmStyle,T>) -> Binding<T> {
        Binding(get:{ self.edit.style[keyPath:key] },set:{ next in
            self.alter(String(describing:key)) { $0.style[keyPath:key] = next }
        })
    }
    func encoding<T>(_ key:WritableKeyPath<FilmExport,T>) -> Binding<T> {
        Binding(get:{ self.profile[keyPath:key] },set:{ next in self.configure { $0[keyPath:key] = next } })
    }

    func select(_ item:FilmBlock,jump:Bool = true) {
        cropMode(false)
        pane = .clip;selected = item.id
        // What is visible at once needs no jump, so the next block can begin at the same moment.
        let fades = !item.effect.changesTime && item.fade > 0
        if jump && (transport.time < item.start || transport.time >= item.end || fades && transport.time == item.start) {
            transport.seek(item.start+min(item.length*0.5,max(item.fade,0.15)))
        }
    }
    func add(_ effect:FilmEffect) {
        guard !busy else { return }
        let available = edit.end-edit.start
        let minimum = min(available,effect == .zoom ? 0.3:step)
        let position = min(max(edit.start,transport.time),edit.end-minimum)
        var item = FilmBlock(effect,at:position,duration:duration)
        let ideal = min(effect == .cut || effect == .hold ? 1:2.5,max(minimum,available*0.29))
        item.start = position;item.end = min(position+ideal,edit.end)
        if effect == .mask {
            item.area = CGRect(x:0.25,y:0.38,width:0.5,height:0.24).using(edit.crop.size).offsetBy(dx:edit.crop.minX,dy:edit.crop.minY)
        } else if effect == .zoom {
            item.focus = signals.pointer(position)?.position ?? CGPoint(x:edit.crop.midX,y:edit.crop.midY)
        } else if effect == .caption { item.content = tr("Підпис","Caption","Подпись") }
        if alter(nil,{ $0.blocks.append(item) }) { select(item) }
        else { note(tr("Залиш принаймні один кадр.","Keep at least one frame.","Оставь хотя бы один кадр.")) }
    }
    func remove(_ id:UUID) {
        alter { $0.blocks.removeAll { $0.id == id } }
        if selected == id { selected = nil }
    }
    func duplicate(_ item:FilmBlock) {
        var copy = item
        copy.id = UUID();copy.automatic = false
        copy.start = min(duration-item.length,item.end)
        copy.end = min(duration,copy.start+item.length)
        if alter(nil,{ $0.blocks.append(copy) }) { select(copy) }
    }
    func clip(start:Bool,time:Double) {
        alter(start ? "in":"out") { value in
            if start { value.start = max(0,min(time,value.end-step)) }
            else { value.end = min(duration,max(time,value.start+step)) }
        }
    }
    func fit(_ ratio:CGFloat?) {
        alter { edit in
            guard let ratio,ratio > 0 else { edit.crop = .filmUnit;return }
            let aspect = source.size.width/source.size.height
            let width = min(1,ratio/aspect),height = min(1,aspect/ratio)
            edit.crop = .init(x:(1-width)/2,y:(1-height)/2,width:width,height:height)
        }
    }
    func replaceCaptions(_ entries:[FilmBlock]) {
        guard !entries.isEmpty else { return }
        if alter(nil,{ value in
            value.blocks.removeAll { $0.effect == .caption }
            value.blocks += entries;value.style.subtitles = true
        }) {
            selected = entries.first?.id;pane = .captions
            transport.seek(entries[0].start)
        }
    }

    private func changed(refresh:Bool = true) {
        if selected != nil && focus == nil { selected = nil }
        if profile.longSide > 0 && !sides.contains(profile.longSide) { profile.longSide = 0 }
        if refresh { transport.update(edit,original:cropping) }
        revision += 1;dirty = true
        autosave?.cancel()
        autosave = Task { @MainActor [weak self] in
            do { try await Task.sleep(for:.milliseconds(510)) } catch { return }
            _ = await self?.persist()
        }
    }
    @discardableResult private func persist() async -> Bool {
        guard dirty else { return true }
        let version = revision
        do {
            try await delivery.store.save(current.project,source:source.url,revision:version,file:original.file)
            if version == revision { dirty = false }
            return true
        } catch is CancellationError { return false }
        catch { note(error.localizedDescription,error:true);return false }
    }
    func flush() async -> Bool {
        autosave?.cancel();autosave = nil
        if let job { await job.value }
        if let speechJob { speechJob.cancel();await speechJob.value }
        return await persist() && !dirty
    }
    func close() {
        transport.close()
        autosave?.cancel();gestureTimer?.cancel();messageTask?.cancel();speechJob?.cancel()
        cancelWork()
    }
}
