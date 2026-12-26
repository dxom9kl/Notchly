import AppKit
import Combine

enum StudioAction:String,Identifiable,CaseIterable,Codable {
    case close,open,paste,copy,save,project,share,pin,recognize,translate,redact,addImage,backdrop,history,upload
    var id:Self { self }
    var symbol:String {
        switch self {
        case .close: "xmark"
        case .open: "folder"
        case .paste: "doc.on.clipboard"
        case .copy: "doc.on.doc"
        case .save: "square.and.arrow.down.fill"
        case .project: "square.stack.3d.up"
        case .share: "square.and.arrow.up"
        case .upload: "icloud.and.arrow.up"
        case .pin: "pin.fill"
        case .recognize: "text.viewfinder"
        case .translate: "character.bubble"
        case .redact: "eye.slash"
        case .addImage: "photo.badge.plus"
        case .backdrop: "photo"
        case .history: "clock.arrow.circlepath"
        }
    }
    var title:String {
        switch self {
        case .close: tr("Закрити","Close")
        case .open: tr("Відкрити файл…","Open file…","Открыть файл…")
        case .paste: tr("Вставити","Paste")
        case .copy: tr("Скопіювати зображення","Copy image","Скопировать изображение")
        case .save: tr("Зберегти як…","Save as…","Сохранить как…")
        case .project: tr("Зберегти проєкт із шарами…","Save layered project…","Сохранить проект со слоями…")
        case .share: tr("Поділитися","Share")
        case .upload: tr("Надіслати…","Upload…","Отправить…")
        case .pin: tr("Закріпити","Pin")
        case .recognize: tr("Текст і QR","Text and QR","Текст и QR")
        case .translate: tr("Перекласти","Translate","Перевести")
        case .redact: tr("Знайти приватні дані","Find private information","Найти личные данные")
        case .addImage: tr("Додати зображення…","Add image…","Добавить изображение…")
        case .backdrop: tr("Власний фон…","Custom background…","Свой фон…")
        case .history: tr("Історія","History")
        }
    }
}

struct StudioSkin:Equatable {
    var accent:UInt32
    var panel:UInt32
    var canvas:UInt32
    /// Choose artwork-independent controls even for a custom white toolbar
    /// or a dark canvas with a bright accent.
    static func luminance(_ rgb:UInt32) -> Double {
        func linear(_ shift:Int) -> Double {
            let c = Double((rgb >> shift) & 255)/255
            return c <= 0.04045 ? c/12.92:pow((c+0.055)/1.055,2.4)
        }
        return linear(16)*0.2126+linear(8)*0.7152+linear(0)*0.0722
    }
    static func darkInk(on rgb:UInt32) -> Bool {
        let light = luminance(rgb)+0.05
        return light/0.05 >= 1.05/light
    }
    var tint:UInt32 {
        let a = Self.luminance(accent)+0.05,b = Self.luminance(panel)+0.05
        if max(a,b)/min(a,b) >= 3 { return accent }
        return Self.darkInk(on:panel) ? 0x12131a:0xf5f6ff
    }
    static let standard = StudioSkin(accent:0x0687fa,panel:0x252526,canvas:0x1b1b1c)
    static let names = ["Graphite","Lagoon","Plum","Sage","Terracotta","Midnight"]
    static let presets:[Self] = [.standard,
        .init(accent:0x008fba,panel:0x172f3b,canvas:0x10212b),
        .init(accent:0x905af4,panel:0x312643,canvas:0x1f1829),
        .init(accent:0x15876c,panel:0x26382e,canvas:0x17241d),
        .init(accent:0xc54d38,panel:0x422d28,canvas:0x281c19),
        .init(accent:0x535dde,panel:0x202139,canvas:0x111222)]
    static let undoKeys:[UInt16] = [6,16,32,38,37,40]
    static let undoLetters = ["Z","Y","U","J","L","K"]
}

/// A private per-window document. Geometry is always in physical source pixels.
/// Only expensive raster preparations (Vision, blur, color) run asynchronously.
@MainActor
final class StudioDocument:ObservableObject,Identifiable {
    let id = UUID()
    var name:String
    /// Only set while a fresh region is being edited on its source display.
    @Published var expandCapture:(()->Void)?
    var command:(StudioAction)->Void = { _ in }
    var checkpoint:((StudioPage,StudioCanvas)->Void)?
    var zoomBy:((CGFloat)->Void)?
    var onFocus:()->Void = {}
    var onText:(UUID)->Void = { _ in }
    var finishText:()->Void = {}
    var loadURL:(URL,CGPoint)->Void = { _,_ in }
    var recognizeLines:(Bool)->Void = { _ in }
    var lines = [StudioMarkerLine]()
    var doubleCopies = false
    var pasteboard:NSPasteboard = .general
    private var copiedAt = -1
    var originalURL:URL?
    private(set) var canvas:StudioCanvas
    @Published private(set) var prepared:StudioCanvas
    @Published private(set) var edits:StudioEdits
    @Published var selection = Set<UUID>()
    @Published var tool:StudioTool = .arrow
    @Published var tools = StudioTool.allCases
    @Published var actions = StudioAction.allCases.filter { $0 != .upload }
    @Published var keys = [StudioTool:String]()
    @Published var skin = StudioSkin.standard
    var undoKey:UInt16 = 6
    @Published var styles = [StudioTool:StudioStyle]()
    @Published var stamp = "👍"
    @Published var countFrom:Int?
    @Published var aspect:CGFloat?
    @Published var extend = false
    @Published var smartMarker = false
    @Published var message:String?
    @Published var busy = false
    @Published var cancel: (() -> Void)?
    @Published var fit = true
    @Published var zoom:CGFloat = 1
    @Published var pan = CGPoint.zero
    @Published var processing = false
    @Published var palette:[UInt32] = [0xff3b30,0xff941f,0xffd436,0x3acf62,0x0bbbf6,0x167aff,0xa66bfa,0xff4f90,0xffffff,0x1d1d20]
    @Published var contentStamp = 0
    private var status:Task<Void,Never>?
    private var preparing:Task<Void,Never>?
    private var ready:Appearance?
    private var requested:Appearance?
    private var stored:StudioPage
    private var temporaryTools = [StudioTool]()
    private var buffered:[StudioLayer] = []
    private var clipboardAssets = [UUID:CGImage]()
    private var appliedOnDisk = false
    private struct Appearance:Equatable {
        let correction:StudioCorrection
        let background:UUID?
        let blur:CGFloat
        init(_ page:StudioPage) {
            correction = page.correction
            background = page.frame.kind != .plain ? page.frame.custom:nil
            blur = background == nil ? 0:page.frame.blur
        }
    }
    init(image:CGImage,name:String,scale:CGFloat = 1,page:StudioPage? = nil,assets:[UUID:CGImage] = [:],window:Bool = false) {
        let source = StudioCanvas(image:image,assets:assets)
        self.name = name
        self.canvas = source
        self.prepared = source
        let initial = page ?? StudioPage(image.studioSize,scale:scale)
        edits = StudioEdits(initial)
        stored = initial
        appliedOnDisk = window
        ready = Appearance(StudioPage(image.studioSize))
        prepare()
    }
    deinit { preparing?.cancel();status?.cancel() }
    var page:StudioPage { edits.page }
    var dirty:Bool { stored != page }
    /// Its layers are safe only in the project, not in a flat picture.
    var isProject:Bool { originalURL?.pathExtension.lowercased() == "notchlyshot" }
    var single:StudioLayer? {
        guard selection.count == 1 else { return nil }
        return page.layers.first { selection.contains($0.id) }
    }
    var current:StudioTool { single?.tool ?? tool }
    var style:StudioStyle {
        if let single { return single.style }
        if let custom = styles[current] { return custom }
        return .initial(current)
    }
    var renderable:Bool { !processing && ready == Appearance(page) }
    var canPasteLayers:Bool { !buffered.isEmpty && pasteboard.changeCount == copiedAt }
    var capturedWindow:Bool { appliedOnDisk }

    func note(_ value:String) {
        message = value
        status?.cancel()
        status = Task { @MainActor [weak self] in
            do { try await Task.sleep(for:.seconds(3)) } catch { return }
            self?.message = nil
        }
    }
    func saved(_ state:StudioPage) { stored = state }
    func set(_ next:StudioPage,group:String? = nil) {
        guard next != page else { return }
        guard next.valid,next.assets.isSubset(of:Set(canvas.assets.keys)) else {
            note(tr("Завеликий розмір або пошкоджений шар.","Image too large or invalid layer.","Слишком большой размер или повреждённый слой."))
            return
        }
        edits.set(next,group:group)
        changed()
    }
    func mutate(group:String? = nil,_ body:(inout StudioPage)->Void) {
        var value = page
        body(&value)
        set(value,group:group)
    }
    func undo() { edits.undo();changed() }
    func redo() { edits.redo();changed() }
    func end() { edits.endGroup() }
    private func changed() {
        let viable = Set(page.layers.filter { !$0.hidden && !$0.locked }.map(\.id))
        if !selection.isSubset(of:viable) { selection.formIntersection(viable) }
        if !canvas.assets.isEmpty {
            let kept = edits.references
            if !Set(canvas.assets.keys).isSubset(of:kept) { canvas.assets = canvas.assets.filter { kept.contains($0.key) } }
        }
        prepare()
        contentStamp &+= 1
        checkpoint?(page,canvas)
    }
    private func prepare() {
        let appearance = Appearance(page)
        if appearance == ready {
            if preparing != nil { preparing?.cancel();preparing = nil;requested = nil;processing = false }
            if prepared.assets.keys != canvas.assets.keys { prepared.assets = canvas.assets }
            return
        }
        if appearance == requested { return }
        preparing?.cancel()
        processing = true
        requested = appearance
        let source = canvas,value = page
        preparing = Task { @MainActor [weak self] in
            do { try await Task.sleep(for:.milliseconds(75)) } catch { return }
            let scene = await StudioRenderer.prepare(source,value)
            guard !Task.isCancelled,let self,requested == appearance else { return }
            requested = nil;preparing = nil;processing = false
            if var scene {
                scene.assets = canvas.assets
                prepared = scene;ready = appearance
            } else {
                note(tr("Ефект недоступний. Скинь корекцію або зміни фон.",
                        "Effect unavailable. Reset adjustments or change the background.",
                        "Эффект недоступен. Сбрось коррекцию или смени фон."))
                // No subject was found. With the switch on, the picture couldn't be copied or saved any more.
                if value.correction.cutout { mutate { $0.correction.cutout = false } }
            }
        }
    }
    func choose(_ value:StudioTool) {
        end()
        if value == .image { command(.addImage);return }
        if value == .eyedropper && tool != .eyedropper { temporaryTools = [current] }
        else if value != .eyedropper { temporaryTools = [] }
        selection = []
        tool = value
        onFocus()
    }
    func updateStyle<T>(_ key:WritableKeyPath<StudioStyle,T>,_ value:T,group:String? = nil) {
        var next = style
        next[keyPath:key] = value
        guard next.valid else { return }
        styles[current] = next
        guard !selection.isEmpty else { return }
        let ids = selection
        mutate(group:group) { page in
            for index in page.layers.indices where ids.contains(page.layers[index].id) {
                let old = page.layers[index].style.fontSize
                page.layers[index].style[keyPath:key] = value
                // The box cuts off what doesn't fit, so it grows together with the letters.
                if page.layers[index].tool == .text,page.layers[index].translated != true {
                    var layer = page.layers[index]
                    layer.box.size.width *= layer.style.fontSize/old
                    if layer.textHeight > layer.box.height || layer.style.fontSize != old { layer.box.size.height = layer.textHeight }
                    page.layers[index] = layer
                }
                if key == \StudioStyle.pointer {
                    let box = page.layers[index].box
                    page.layers[index].focus = page.layers[index].style.pointer ? CGPoint(x:box.maxX+box.width,y:box.maxY):nil
                }
                if key == \StudioStyle.fontSize && [.stamp,.number].contains(page.layers[index].tool) {
                    let layer = page.layers[index]
                    let side = next.fontSize * (layer.tool == .number ? 1.8:1.2)
                    page.layers[index].box = .init(x:layer.center.x-side/2,y:layer.center.y-side/2,width:side,height:side)
                }
            }
        }
    }
    func setNumber(_ value:Int) {
        let number = max(1,min(3999,value))
        if let layer = single,layer.tool == .number {
            modify(layer.id) { $0.number = number }
            countFrom = min(3999,number+1)
        } else { countFrom = number }
    }
    func reverseLine() {
        guard let item = single,item.tool.linear else { return }
        modify(item.id) { $0.points.reverse() }
    }
    func modify(_ id:UUID,group:String? = nil,body:(inout StudioLayer)->Void) {
        mutate(group:group) { state in
            if let i = state.layers.firstIndex(where:{ $0.id == id }) { body(&state.layers[i]) }
        }
    }
    func select(_ ids:Set<UUID>) {
        end()
        tool = .select
        selection = ids
        onFocus()
    }
    func selectAll() { select(Set(page.layers.filter { !$0.hidden && !$0.locked }.map(\.id))) }
    func clear() { selection = [];end() }
    func delete() {
        guard !selection.isEmpty else { return }
        let ids = selection
        mutate { $0.layers.removeAll { ids.contains($0.id) && !$0.locked } }
    }
    func copyLayers() {
        copiedAt = pasteboard.changeCount
        buffered = page.layers.filter { selection.contains($0.id) }
        let keys = Set(buffered.compactMap(\.asset))
        clipboardAssets = canvas.assets.filter { keys.contains($0.key) }
    }
    /// The same ⌘C has put the picture on the clipboard.
    func keepLayers() { copiedAt = pasteboard.changeCount }
    func pasteLayers() {
        guard !buffered.isEmpty else { return }
        canvas.assets.merge(clipboardAssets) { _,new in new }
        let layers = buffered.map { item -> StudioLayer in
            var copy = item.moved(x:16,y:16);copy.id = UUID();copy.locked = false;return copy
        }
        mutate { $0.layers += layers }
        select(Set(layers.map(\.id)))
    }
    func duplicate() {
        var next = page
        let ids = next.duplicate(selection)
        set(next);select(ids)
    }
    func move(_ x:CGFloat,_ y:CGFloat) {
        let ids = selection
        let map = page.map
        let a = map.source(.zero),b = map.source(.init(x:x,y:y))
        mutate(group:"nudge") { state in
            for i in state.layers.indices where ids.contains(state.layers[i].id) && !state.layers[i].locked {
                state.layers[i] = state.layers[i].moved(x:b.x-a.x,y:b.y-a.y)
            }
        }
    }
    func order(_ front:Bool) {
        let chosen = page.layers.filter { selection.contains($0.id) }
        mutate { value in
            value.layers.removeAll { self.selection.contains($0.id) }
            value.layers.insert(contentsOf:chosen,at:front ? value.layers.count:0)
        }
    }
    func add(_ image:CGImage,at target:CGPoint? = nil,background:Bool = false) {
        guard image.studioSize.studioAllowed else { return }
        let key = UUID()
        canvas.assets[key] = image
        if background {
            mutate { next in
                next.frame.custom = key
                if next.frame.kind == .plain { next.frame.kind = .card }
                next.frame.transparent = false
            }
        } else {
            let size = image.studioSize,crop = page.crop,map = page.map,turned = page.turns%2 == 1
            let scale = target == nil ? min(1,map.art.width*0.70/size.width,map.art.height*0.70/size.height):1
            let w = size.width*scale,h = size.height*scale
            // The added picture stands upright, also on one that was turned or mirrored.
            let mid = target.map { point -> CGPoint in
                let corner = map.output(point)
                return map.source(.init(x:corner.x+w/2,y:corner.y+h/2))
            } ?? .init(x:crop.midX,y:crop.midY)
            var layer = StudioLayer(.image,CGRect(x:mid.x-w/2,y:mid.y-h/2,width:w,height:h))
            layer.asset = key
            layer.angle = -CGFloat(page.turns)*CGFloat.pi/2
            layer.unmirrorX = page.flipX;layer.unmirrorY = page.flipY
            var state = page
            state.layers.append(layer)
            if let _ = target {
                let a = turned ? h:w,b = turned ? w:h
                state.crop = crop.union(.init(x:mid.x-a/2,y:mid.y-b/2,width:a,height:b)).integral
            }
            if state.valid { set(state);select([layer.id]) }
            else { canvas.assets.removeValue(forKey:key);note(tr("Зображення завелике.","Image too large.","Изображение слишком большое.")) }
        }
    }
    func rotate(_ direction:Int) {
        mutate { $0.turns = ($0.turns+direction+4)%4 }
        resetView()
    }
    func resetView() { fit = true;pan = .zero }
    func pick(_ point:CGPoint,copy:Bool = false) {
        guard let value = StudioRaster.sample(prepared.image,at:point) else { return }
        let code = String(format:"#%06X",value)
        if copy {
            pasteboard.clearContents()
            pasteboard.setString(code,forType:.string)
        } else {
            choose(temporaryTools.last ?? .pen)
            updateStyle(\.color,value)
            if !palette.contains(value) { palette.insert(value,at:0);palette = Array(palette.prefix(12)) }
        }
        note(code)
    }
}

private actor StudioRenderer {
    private static let queue = StudioRenderer()
    static func prepare(_ source:StudioCanvas,_ state:StudioPage) async -> StudioCanvas? {
        await queue.prepareIfNeeded(source,state)
    }
    func prepareIfNeeded(_ source:StudioCanvas,_ state:StudioPage) -> StudioCanvas? {
        guard !Task.isCancelled else { return nil }
        return source.prepared(state)
    }
}
