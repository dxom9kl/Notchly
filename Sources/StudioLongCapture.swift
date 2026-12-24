import SwiftUI
import AppKit
import Combine

actor StudioScrollWorker {
    let book:StudioScrollBook
    init?(_ image:CGImage,limit:Int) {
        guard let book = StudioScrollBook(image,maximum:limit) else { return nil }
        self.book = book
    }
    func include(_ image:CGImage?) -> (StudioScrollBook.Result,Int,CGImage?) {
        let result = image.map(book.append) ?? .still
        switch result {
        case .added,.full:return (result,book.height,book.image(maxSide:520))
        default:return (result,book.height,image == nil ? book.image(maxSide:520):nil)
        }
    }
    func output() -> CGImage? { book.image() }
}

@MainActor
final class StudioScrollStatus:ObservableObject {
    @Published var preview:CGImage?
    @Published var message = ""
    @Published var width = 0
    @Published var height = 0
    @Published var automatic = false
    @Published var speed = 1
    @Published var stalled = false
    @Published var busy = false
    var auto:(Bool)->Void = { _ in }
    var stop:(Bool)->Void = { _ in }
    var cancel:()->Void = {}
    var nudge:()->Void = {}
    var help:String {
        if !message.isEmpty { return message }
        return automatic ? tr("Автопрокрутка","Auto-scroll","Автопрокрутка"):tr("Гортай донизу","Scroll down","Прокручивай вниз")
    }
}

struct StudioLongControls:View {
    @ObservedObject var status:StudioScrollStatus
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Image(systemName:"scroll.fill").foregroundStyle(obLilac)
                Text(StudioCommand.scroll.title).font(.headline)
                Spacer()
                Button(action:status.cancel) { Image(systemName:"xmark").frame(width:18,height:20) }
                    .buttonStyle(.plain).help("Esc")
            }
            ZStack {
                Color.white.opacity(0.055)
                if let image = status.preview {
                    Image(decorative:image,scale:1).resizable().interpolation(.high).scaledToFit()
                        .padding(7).shadow(color:.black.opacity(0.38),radius:4)
                }
                if status.busy { ProgressView().controlSize(.small) }
            }.frame(height:174).clipShape(.rect(cornerRadius:10))
            HStack {
                Text("\(status.width) × \(status.height)").monospacedDigit().font(.system(size:12,weight:.medium))
                Spacer()
                Button(action:status.nudge) { Image(systemName:"arrow.clockwise") }
                    .help(tr("Перевірити ще раз","Check again")).buttonStyle(.plain)
            }
            Text(status.help).frame(maxWidth:.infinity,minHeight:37,alignment:.topLeading).lineLimit(3)
                .font(.system(size:11.5,weight:.medium)).foregroundStyle(status.stalled ? .orange:Color.white.opacity(0.72))
            HStack(spacing:4) {
                Toggle("Auto",isOn:.init(get:{ status.automatic },set:{ status.auto($0) }))
                    .toggleStyle(.switch).controlSize(.small)
                Spacer()
                Picker("",selection:$status.speed) {
                    ForEach(0..<4) { i in Text(["0.5×","1×","1.5×","2×"][i]).tag(i) }
                }.labelsHidden().frame(width:70)
            }
            HStack {
                Button { status.stop(true) } label:{ Image(systemName:"doc.on.doc").frame(width:22,height:22) }
                    .help(tr("Скопіювати","Copy")+"  ⌘C")
                Button { status.stop(false) } label:{
                    Label(tr("Готово","Done"),systemImage:"checkmark").fontWeight(.semibold).foregroundStyle(.black)
                        .frame(maxWidth:.infinity,minHeight:28).background(obLilac,in:.rect(cornerRadius:7)).contentShape(Rectangle())
                }.buttonStyle(.plain).help("↩")
            }.disabled(status.busy)
        }.font(.system(size:12)).foregroundStyle(.white).padding(13)
            .frame(width:212,height:396).background(.black.opacity(0.91),in:.rect(cornerRadius:21))
            .overlay(RoundedRectangle(cornerRadius:21).strokeBorder(.white.opacity(0.18)))
    }
}

@MainActor
final class StudioLongCapture {
    private let selection:StudioSelection
    private let options:StudioOptions
    private let target:StudioScrollTarget
    private let worker:StudioScrollWorker
    let status = StudioScrollStatus()
    private var surface:StudioSurface?
    private var border:StudioFloatingPanel?,toolbar:StudioFloatingPanel?
    private var timer:Task<Void,Never>?
    private var output:Task<Void,Never>?
    private var monitor:Any?,local:Any?
    private var lastEvent = Date.distantPast
    private var still = 0,misses = 0
    private var closed = false
    var accessPaused = false {
        didSet {
            guard accessPaused,!closed,status.automatic else { return }
            timer?.cancel()
            stopOn(SurfaceError.denied.localizedDescription)
        }
    }
    var completion:(CGImage?,Bool)->Void = { _,_ in }
    var failed:(String)->Void = { _ in }
    init?(_ selection:StudioSelection,options:StudioOptions) {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let cap = Int(options.number("scroll.maximum",30000,0...65535))
        guard let target = StudioScrollTarget(selection,top:top),
              let worker = StudioScrollWorker(selection.image,limit:cap) else { return nil }
        self.selection = selection;self.options = options
        self.target = target;self.worker = worker
        status.speed = Int(options.number("scroll.speed",1,0...3))
        status.width = selection.image.width;status.height = selection.image.height
        status.auto = { [weak self] in self?.automatic($0) }
        status.cancel = { [weak self] in self?.cancel() }
        status.stop = { [weak self] in self?.finish(copy:$0) }
        status.nudge = { [weak self] in self?.activity() }
    }
    func begin() {
        status.busy = true
        let frame = selection.screenFrame
        border = .border(frame,color:obLilac)
        let box = StudioPlacement.controls(.init(width:212,height:396),near:frame,on:selection.display.frame)
        let panel = StudioFloatingPanel(frame:box,content:StudioLongControls(status:status),key:true)
        panel.keys = { [weak self] event in
            switch event.keyCode {
            case 53:self?.cancel()
            case 36,76:self?.finish(copy:false)
            case 8 where event.modifierFlags.contains(.command):self?.finish(copy:true)
            default:return false
            }
            return true
        }
        toolbar = panel
        border?.orderFrontRegardless();panel.makeKeyAndOrderFront(nil)
        timer = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                guard target.current() else { throw SurfaceError.target }
                let device = try await StudioSurface.open(selection)
                guard !closed,!Task.isCancelled else { return }
                surface = device
                status.preview = await worker.include(nil).2
                guard !closed,!Task.isCancelled else { return }
                status.busy = false
                watch()
                if options.flag("scroll.auto") { automatic(true) }
            } catch {
                if !closed,!Task.isCancelled { close();failed(error.localizedDescription) }
            }
        }
    }
    func cancel() {
        guard !closed else { return }
        close();completion(nil,false)
    }
    func finish(copy:Bool) {
        guard !closed,!status.busy else { return }
        status.busy = true
        timer?.cancel()
        output = Task { @MainActor [weak self] in
            guard let self else { return }
            // A stopped animation may have settled between the last wheel
            // event and the keystroke. Give the final stable frame one turn.
            if !status.stalled,!status.automatic,let surface,target.current() {
                if let frame = try? await surface.frame(),!Task.isCancelled,target.current() {
                    _ = await worker.include(frame)
                }
            }
            let picture = await worker.output()
            guard !closed,!Task.isCancelled else { return }
            close()
            if let picture { completion(picture,copy) } else { failed(StudioFailure.render.localizedDescription) }
        }
    }

    private func close() {
        closed = true
        timer?.cancel();timer = nil;output?.cancel();output = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let local { NSEvent.removeMonitor(local) }
        monitor = nil;local = nil;surface = nil
        border?.remove();toolbar?.remove();border = nil;toolbar = nil
    }
    private func watch() {
        let mask:NSEvent.EventTypeMask = [.scrollWheel,.leftMouseDragged,.leftMouseUp]
        monitor = NSEvent.addGlobalMonitorForEvents(matching:mask) { [weak self] _ in
            if let self,selection.screenFrame.contains(NSEvent.mouseLocation) { activity() }
        }
        local = NSEvent.addLocalMonitorForEvents(matching:mask) { [weak self] event in
            if let self,selection.screenFrame.contains(NSEvent.mouseLocation) { activity() }
            return event
        }
        timer = nil
    }
    private func automatic(_ active:Bool) {
        if active && accessPaused { stopOn(SurfaceError.denied.localizedDescription);return }
        if active && !AXIsProcessTrusted() {
            status.message = tr("Дозволь універсальний доступ або гортай вручну.","Allow Accessibility or scroll manually.",
                                "Разреши универсальный доступ или прокручивай вручную.")
            status.stalled = true;status.automatic = false;return
        }
        guard active != status.automatic else { return }
        status.automatic = active
        activity()
    }
    private func activity() {
        guard !closed,!status.busy,surface != nil else { return }
        lastEvent = .now
        guard timer == nil else { return }
        misses = 0;still = 0;status.stalled = false;status.message = ""
        timer = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { timer = nil }
            while !closed,!Task.isCancelled {
                if status.automatic {
                    guard !accessPaused,target.advance() else { stopOn(SurfaceError.target.localizedDescription);return }
                    do { try await Task.sleep(for:.milliseconds([740,440,320,235][status.speed])) }
                    catch { return }
                } else {
                    do { try await Task.sleep(for:.milliseconds(67)) } catch { return }
                }
                guard !Task.isCancelled,!status.busy,let surface else { return }
                guard target.current() else { stopOn(SurfaceError.target.localizedDescription);return }
                do {
                    let frame = try await surface.frame()
                    guard !Task.isCancelled,!closed,target.current() else {
                        if !Task.isCancelled { stopOn(SurfaceError.target.localizedDescription) }
                        return
                    }
                    let (event,size,picture) = await worker.include(frame)
                    guard !closed,!Task.isCancelled else { return }
                    if let picture { status.preview = picture }
                    status.height = size
                    switch event {
                    case .added:still = 0;misses = 0;status.message = "";status.stalled = false
                    case .still:still += 1
                    case .miss,.backward:misses += 1
                    case .full:
                        stopOn(tr("Досягнуто межі висоти.","Height limit reached.","Достигнут предел высоты."));return
                    }
                    if misses >= (status.automatic ? 1:3) {
                        stopOn(tr("Повернись трохи вище, а потім гортай повільніше.","Scroll back a little, then move more slowly.",
                                  "Вернись немного выше и прокручивай медленнее."));return
                    }
                    if status.automatic,still >= 2 {
                        status.automatic = false
                        status.message = tr("Кінець сторінки","End of page","Конец страницы");return
                    }
                    if !status.automatic,Date().timeIntervalSince(lastEvent) > 0.32 { return }
                } catch { stopOn(error.localizedDescription);return }
            }
        }
    }
    private func stopOn(_ message:String) {
        status.stalled = true;status.automatic = false;status.message = message
    }
}
