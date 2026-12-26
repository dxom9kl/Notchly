import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

@MainActor
final class StudioCenter:NSObject,ObservableObject {
    let defaults:UserDefaults
    let vault:StudioVault
    let cloud:CloudDesk
    @Published var revealCloud = false
    let pasteboard:NSPasteboard
    @Published var options:StudioOptions {
        didSet {
            guard oldValue != options else { return }
            if let bytes = try? JSONEncoder().encode(options) { defaults.set(bytes,forKey:StudioOptions.key) }
            if oldValue.limit != options.limit || oldValue.newestEdit != options.newestEdit { reload() }
            // "Never" must not leave the old pictures on the disk. The dialog asks before anything is deleted.
            if options.limit == 0,oldValue.limit != 0 { DispatchQueue.main.async { [weak self] in self?.clear() } }
            for window in documents.values { configure(window.doc) }
        }
    }
    @Published var refused = Set<StudioCommand>()
    @Published private(set) var records = [StudioRecord]()
    @Published var warning:String?
    @Published var busy = false
    var askForCapture:(StudioCommand)->Void = { _ in }
    var dismissed:()->Void = {}
    var openSettings:()->Void = {}
    /// The Dock of Notchly, which is part of the screen in a recording as well.
    var dockWindows:()->Set<CGWindowID> = { [] }
    var folder:()->URL = { FileManager.default.urls(for:.picturesDirectory,in:.userDomainMask)[0].appendingPathComponent("Notchly") }
    var wordsCopied:(String)->Void = { _ in }
    var copyText:(String)->Void = { text in NSPasteboard.general.clearContents();NSPasteboard.general.setString(text,forType:.string) }
    var onCopy:(Data)->Void = { _ in }
    var onSave:(URL)->Void = { _ in }
    var openMovie:(URL)->Void = { _ in }
    var showRecordings:()->Void = {}
    /// The original of a recording was removed from the history.
    var discardMovie:(URL)->Void = { _ in }
    var pin:(CGImage)->Void = { _ in }
    var showPreview:(StudioSnapshot,StudioOutput,URL?)->Void = { _,_,_ in }
    var previewWindow:NSWindow?
    var library:NSWindow?
    var reader:NSWindow?
    var documents = [UUID:StudioEditorWindow]()
    var readerJob:Task<Void,Never>?
    var readerToken:UUID?
    var activeReads = [UUID:Task<Void,Never>]()
    var activeReadTokens = [UUID:UUID]()
    var fileJobs = [UUID:Task<Void,Never>]()
    var shares = [UUID:NSSharingServicePicker]()
    var libraryTask:Task<Void,Never>?
    var deliveryCounter = 0
    var thumbnailController:AnyObject?

    init(defaults:UserDefaults = .standard,pasteboard:NSPasteboard = .general,vault:StudioVault = StudioVault()) {
        self.defaults = defaults;self.pasteboard = pasteboard;self.vault = vault
        self.cloud = CloudDesk(defaults)
        self.options = StudioOptions.read(defaults.data(forKey:StudioOptions.key)) ?? StudioOptions()
        super.init()
        cloud.writeLink = { [weak self] link in self?.copyText(link) }
        cloud.settings = { [weak self] in self?.revealCloud = true;self?.openSettings() }
        cloud.optionsChanged = { [weak self] in
            guard let self else { return }
            for window in self.documents.values { self.configure(window.doc) }
            self.objectWillChange.send()
        }
    }
    func shutdown() {
        cloud.shutdown()
        libraryTask?.cancel();readerJob?.cancel()
        for task in activeReads.values { task.cancel() }
        library?.orderOut(nil);reader?.orderOut(nil)
        for window in documents.values { window.window.orderOut(nil) }
    }
    func note(_ message:String) {
        warning = message
        if library?.isVisible != true { show() }
    }
    func show() {
        if library == nil {
            let root = StudioLibrary(center:self)
            library = Self.window(title:"Notchly Studio",preferred:.init(width:970,height:680),
                                  minimum:.init(width:685,height:495),content:root)
            library?.setFrameAutosaveName("Notchly.Studio.Library")
        }
        reload()
        bring(library)
    }
    func reload() {
        libraryTask?.cancel()
        if options.limit == 0 { records = [];return }
        libraryTask = Task { @MainActor [weak self,vault,options] in
            let recent = await vault.items(recentEdit:options.newestEdit)
            guard !Task.isCancelled,let self else { return }
            records = options.limit < 0 ? recent:Array(recent.prefix(options.limit))
        }
    }
    /// Where Notchly's own Dock lies. It floats above ordinary windows, so nothing behind it can be clicked.
    static var dock:(NSScreen)->CGRect? = { _ in nil }
    static func usableFrame(_ display:NSScreen?) -> CGRect {
        var bounds = display?.visibleFrame ?? .init(x:0,y:0,width:1440,height:900)
        if let box = display.flatMap(dock),box.midY < bounds.midY,box.maxY+6 > bounds.minY {
            bounds.size.height -= box.maxY+6-bounds.minY
            bounds.origin.y = box.maxY+6
        }
        return bounds
    }
    static func editorFrame(_ preferred:CGSize,on display:NSScreen?) -> CGRect {
        let bounds = usableFrame(display)
        let w = min(preferred.width,max(520,bounds.width-32))
        let h = min(preferred.height,max(420,bounds.height-26))
        return CGRect(x:bounds.midX-w/2,y:bounds.midY-h/2,width:w,height:h)
    }
    static func window<V:View>(title:String,preferred:CGSize,minimum:CGSize,capture:Bool = false,
                               sourceFrame:CGRect? = nil,content:V) -> NSWindow {
        let box = sourceFrame ?? editorFrame(preferred,on:NSScreen.screens.first(where:{ $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main)
        let window:NSWindow
        if capture {
            window = StudioCaptureWindow(contentRect:box,styleMask:[.borderless,.closable,.resizable,.miniaturizable],
                                         backing:.buffered,defer:false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.animationBehavior = .none
            if sourceFrame != nil {
                window.styleMask.remove(.resizable)
                window.collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary]
                window.setFrame(box,display:false)
            }
        } else {
            window = NSWindow(contentRect:box,styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
        }
        window.title = title;window.isReleasedWhenClosed = false;window.tabbingMode = .disallowed
        window.contentMinSize = .init(width:min(minimum.width,box.width),height:min(minimum.height,box.height))
        window.isRestorable = false
        window.acceptsMouseMovedEvents = true
        let host = NSHostingView(rootView:content)
        host.sizingOptions = [];host.autoresizingMask = [.width,.height]
        host.frame = CGRect(origin:.zero,size:box.size)
        window.contentView = host
        return window
    }
    func bring(_ window:NSWindow?) {
        NSApp.activate(ignoringOtherApps:true)
        window?.makeKeyAndOrderFront(nil)
    }
    func perform(_ command:StudioCommand) {
        warning = nil
        switch command {
        case .editPaste:fromClipboard(pin:false)
        case .pinPaste:fromClipboard(pin:true)
        case .history:show()
        case .clear:clear()
        default:
            library?.orderOut(nil)
            dismissed()
            askForCapture(command)
        }
    }
    func configure(_ doc:StudioDocument) {
        doc.doubleCopies = options.doubleClick
        doc.skin = options.skin;doc.undoKey = StudioSkin.undoKeys[options.undoIndex]
        doc.tools = options.tools
        doc.actions = options.actions.filter { $0 != .upload || cloud.active }
        doc.keys = Dictionary(uniqueKeysWithValues:StudioTool.allCases.map { ($0,options.letter($0)) })
        if !doc.tools.contains(doc.tool) { doc.choose(.select) }
    }
    func open(_ url:URL) {
        guard url.isFileURL else { return }
        if (UTType(filenameExtension:url.pathExtension)?.conforms(to:.movie) == true)
            || ["notchlyfilm","gif"].contains(url.pathExtension.lowercased()) { openMovie(url);return }
        if let other = documents.values.first(where:{ $0.doc.originalURL?.standardizedFileURL == url.standardizedFileURL }) {
            bring(other.window);return
        }
        Task { @MainActor [weak self] in
            do {
                let value = try await Task.detached(priority:.userInitiated) { try StudioSnapshot.open(url) }.value
                self?.edit(value,url:url)
            } catch { self?.note(error.localizedDescription) }
        }
    }
    func choose(_ doc:StudioDocument? = nil,background:Bool = false) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = doc == nil
        panel.allowedContentTypes = [.image]
        if doc == nil {
            panel.allowedContentTypes += [.movie]
            for ext in [StudioSnapshot.ext,"notchlyfilm"] {
                if let type = UTType(filenameExtension:ext) { panel.allowedContentTypes.append(type) }
            }
        }
        panel.begin { [weak self] response in
            guard let self,response == .OK else { return }
            if let doc,let url = panel.url { self.insert(url,in:doc,background:background);return }
            for url in panel.urls.prefix(10) { self.open(url) }
        }
    }
    func insert(_ url:URL,in doc:StudioDocument,at point:CGPoint? = nil,background:Bool = false) {
        Task { @MainActor [weak doc] in
            let image = await Task.detached(priority:.userInitiated) { StudioRaster.image(url) }.value
            if let image { doc?.add(image,at:point,background:background) }
            else { doc?.note(StudioFailure.input.localizedDescription) }
        }
    }
    func fromClipboard(pin:Bool,into doc:StudioDocument? = nil) {
        if let data = pasteboard.data(forType:.png) ?? pasteboard.data(forType:.tiff),
           let image = StudioRaster.image(data) {
            if pin { self.pin(image) }
            else if let doc { doc.add(image) }
            else { edit(image,name:tr("Буфер","Clipboard")) }
            return
        }
        if let file = (pasteboard.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL])?.first {
            if pin,let image = StudioRaster.image(file) { self.pin(image) }
            else if let doc { insert(file,in:doc) }
            else if !pin { open(file) }
            return
        }
        if let text = pasteboard.string(forType:.string),!text.isEmpty {
            if let doc {
                var layer = StudioLayer(.text,doc.page.crop.insetBy(dx:doc.page.crop.width*0.1,dy:doc.page.crop.height*0.1))
                layer.text = String(text.prefix(12000))
                doc.mutate { $0.layers.append(layer) };doc.select([layer.id])
            } else if let picture = Self.noteImage(text) {
                if pin { self.pin(picture) }
                else { edit(picture,name:tr("Текст","Text")) }
            }
            return
        }
        let message = tr("У буфері немає тексту або зображення.","The clipboard has no text or image.","В буфере нет текста или изображения.")
        if let doc { doc.note(message) } else { note(message) }
    }
    static func noteImage(_ text:String) -> CGImage? {
        let value = String(text.prefix(7000)),width:CGFloat = 840
        let attrs:[NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize:32)]
        let height = (value as NSString).boundingRect(with:.init(width:width-88,height:8000),options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:attrs).height
        let size = CGSize(width:width,height:max(142,min(8192,ceil(height)+96)))
        guard let c = StudioRaster.context(size) else { return nil }
        c.translateBy(x:0,y:size.height);c.scaleBy(x:1,y:-1)
        c.setFillColor(StudioRaster.color(0xfff3bd))
        c.addPath(CGPath(roundedRect:.init(origin:.zero,size:size),cornerWidth:27,cornerHeight:27,transform:nil));c.fillPath()
        var style = StudioStyle.initial(.text)
        style.color = 0x231e16;style.fontSize = 32;style.bold = false
        StudioCanvas.text(value,style:style,in:CGRect(origin:.zero,size:size).insetBy(dx:44,dy:43),on:c)
        return c.makeImage()
    }
}
