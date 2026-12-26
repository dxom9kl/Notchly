import AppKit
import Combine
import SwiftUI

/// Borderless windows have no standard close button. Keep the editor’s
/// responder chain and route close requests through its usual save checks.
@MainActor
final class StudioCaptureWindow:NSWindow {
    override var canBecomeKey:Bool { true }
    override var canBecomeMain:Bool { true }
    override func performClose(_ sender:Any?) {
        guard attachedSheet == nil, delegate?.windowShouldClose?(self) != false else { return }
        close()
    }
}

@MainActor
final class StudioEditorWindow:NSObject,NSWindowDelegate {
    weak var owner:StudioCenter?
    let doc:StudioDocument
    let window:NSWindow
    var record:UUID?
    var releasing = false
    /// A new capture: copying it saves the file too if the settings say so, like Done did before.
    var saves = false
    var saved:URL?
    var lastReading:(key:StudioReadKey,value:StudioReading)?
    private var invalidateReading:AnyCancellable?
    private var placement:StudioRegionLayout?
    init(owner:StudioCenter,doc:StudioDocument,record:UUID?,capture:Bool = false,placement:StudioRegionLayout? = nil) {
        self.owner = owner; self.doc = doc; self.record = record
        self.placement = placement
        let image = doc.page.map.size
        let size = CGSize(width:min(1530,max(capture ? 870:940,image.width/doc.page.scale+(capture ? 56:128))),
                          height:min(1080,max(capture ? 354:640,image.height/doc.page.scale+182)))
        let view = StudioEditor(doc:doc,floating:capture,placement:placement).ignoresSafeArea(.container)
        window = StudioCenter.window(title:doc.name,preferred:size,minimum:.init(width:698,height:capture ? 302:514),
                                     capture:capture,sourceFrame:placement?.screen,content:view)
        super.init()
        invalidateReading = doc.$contentStamp.dropFirst().sink { [weak self] _ in
            self?.lastReading = nil
        }
        if !capture {
            window.styleMask.insert(.fullSizeContentView)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
        }
        if let placement {
            doc.expandCapture = { [weak self] in
                guard let self else { return }
                self.doc.finishText()
                self.endPlacement()
                self.window.styleMask.insert(.resizable)
                self.window.collectionBehavior = []
                self.window.setFrame(StudioCenter.editorFrame(size,on:self.window.screen ?? NSScreen.main),display:true)
                self.doc.onFocus()
            }
            // A rearranged display must not strand the selection or its controls.
            let original = placement.screen
            let display = window.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            let scale = window.backingScaleFactor
            screenChange = NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,
                                                                   object:nil,queue:.main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let current = self.window.screen
                    let number = current?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
                    guard current?.frame != original || number != display || self.window.backingScaleFactor != scale else { return }
                    self.doc.expandCapture?()
                }
            }
        }
        if !capture { window.appearance = NSAppearance(named:.darkAqua) }
        window.delegate = self
    }
    private var screenChange:NSObjectProtocol?
    // Cover the live menu bar and floating controls while drawing. Give key
    // panels (including the system file picker) the usual window ordering.
    func windowDidBecomeKey(_ notification:Notification) {
        if placement != nil { window.level = .init(rawValue:NSWindow.Level.mainMenu.rawValue+3) }
    }
    func windowDidResignKey(_ notification:Notification) {
        if placement != nil { window.level = .normal }
    }
    private func endPlacement() {
        guard let placement else { return }
        placement.frozen = nil
        self.placement = nil
        window.level = .normal
        doc.expandCapture = nil
        if let screenChange { NotificationCenter.default.removeObserver(screenChange);self.screenChange = nil }
    }
    deinit {
        if let screenChange { NotificationCenter.default.removeObserver(screenChange) }
    }
    func windowShouldClose(_ sender:NSWindow) -> Bool {
        doc.finishText()
        if releasing { return true }
        if let cancel = doc.cancel { cancel() }
        if doc.busy { return false }
        if !doc.dirty { return true }
        askToSave { _ in }
        return false
    }
    func askToSave(_ reply:@escaping (Bool)->Void) {
        guard window.attachedSheet == nil else { reply(false);return }
        let alert = NSAlert()
        alert.messageText = tr("Зберегти зміни?","Save changes?","Сохранить изменения?")
        alert.informativeText = doc.name
        alert.addButton(withTitle:tr("Зберегти…","Save…","Сохранить…"))
        alert.addButton(withTitle:tr("Скасувати","Cancel"))
        alert.addButton(withTitle:tr("Без збереження","Discard","Не сохранять"))
        alert.beginSheetModal(for:window) { [weak self] answer in
            guard let self,let owner else { reply(true);return }
            if answer == .alertFirstButtonReturn {
                if doc.isProject { owner.saveProject(self);reply(false) } else { owner.save(self,thenClose:true,completion:reply) }
            }
            else if answer == .alertThirdButtonReturn { close();reply(true) }
            else { reply(false) }
        }
    }
    func close() { releasing = true;window.close() }
    func windowWillClose(_ notification:Notification) {
        lastReading = nil
        invalidateReading = nil
        endPlacement()
        owner?.closed(self)
        window.delegate = nil
        window.contentView = nil
    }
}

extension StudioCenter {
    func allowTermination() async -> Bool {
        for editor in Array(documents.values) {
            guard documents[editor.doc.id] != nil else { continue }
            editor.doc.finishText()
            guard editor.doc.dirty else { continue }
            bring(editor.window)
            let allowed:Bool = await withCheckedContinuation { reply in
                editor.askToSave { reply.resume(returning:$0) }
            }
            if !allowed { return false }
        }
        while let task = fileJobs.values.first { await task.value }
        return !documents.values.contains { $0.doc.dirty }
    }
    func edit(_ image:CGImage,name:String,scale:CGFloat = 1,window:Bool = false,capture:Bool = false) {
        guard image.studioSize.studioAllowed else { note(StudioFailure.render.localizedDescription);return }
        edit(.init(page:.init(image.studioSize,scale:scale),source:.init(image:image),name:name,wasWindow:window),capture:capture)
    }
    @discardableResult
    func edit(_ scene:StudioSnapshot,url:URL? = nil,record:UUID? = nil,show:Bool = true,capture:Bool = false,
              placement:StudioRegionLayout? = nil) -> StudioEditorWindow {
        if let record,let other = documents.values.first(where:{ $0.record == record }) {
            if show { bring(other.window) }
            return other
        }
        let doc = StudioDocument(image:scene.source.image,name:scene.name,page:scene.page,
                                 assets:scene.source.assets,window:scene.wasWindow)
        doc.pasteboard = pasteboard
        doc.originalURL = url
        configure(doc)
        if let colors = options.colors { doc.palette = colors }
        for (key,value) in options.styles { if let tool = StudioTool(rawValue:key) { doc.styles[tool] = value } }
        let window = StudioEditorWindow(owner:self,doc:doc,record:record,capture:capture,placement:capture ? placement:nil)
        doc.command = { [weak self,weak window] kind in
            guard let window else { return }
            self?.act(kind,on:window)
        }
        doc.loadURL = { [weak self,weak doc] file,point in
            guard let doc else { return }
            self?.insert(file,in:doc,at:point)
        }
        doc.recognizeLines = { [weak self,weak window] on in
            guard let window else { return }
            if on { self?.scan(window,mode:.text,markers:true) }
            else { self?.cancelRead(window.doc.id) }
        }
        if doc.expandCapture == nil,let last = documents.values.first(where:{ $0.window.isVisible && $0.doc.expandCapture == nil })?.window {
            _ = window.window.cascadeTopLeft(from:.init(x:last.frame.minX+20,y:last.frame.maxY-24))
        }
        documents[doc.id] = window
        if show { bring(window.window) }
        return window
    }
    func closed(_ editor:StudioEditorWindow) {
        let doc = editor.doc
        cancelRead(doc.id)
        documents[doc.id] = nil
        shares[doc.id] = nil
        var new = options
        new.colors = doc.palette
        for (key,value) in doc.styles { new.styles[key.rawValue] = value }
        if new != options { options = new }
    }

    func act(_ action:StudioAction,on target:StudioEditorWindow) {
        let doc = target.doc
        doc.finishText()
        guard !doc.busy || action == .close else { return }
        switch action {
        case .close:target.window.performClose(nil)
        case .open:choose()
        case .addImage:choose(doc)
        case .backdrop:choose(doc,background:true)
        case .paste:fromClipboard(pin:false,into:doc)
        case .save:save(target)
        case .project:saveProject(target)
        case .copy,.share,.pin:deliver(target,action:action)
        case .upload:cloud.offer(StudioSnapshot(doc))
        case .recognize:scan(target,mode:.text)
        case .translate:scan(target,mode:.translation)
        case .redact:scan(target,mode:.privacy)
        case .history:show()
        }
    }

    func report(_ error:Error,to doc:StudioDocument? = nil) {
        if error is CancellationError { return }
        let message = (error as? StudioFailure)?.localizedDescription ?? StudioFailure.write.localizedDescription
        if let doc { doc.note(message) } else { note(message) }
    }
    func share(_ items:[Any],id:UUID,window:NSWindow) {
        guard let source = window.contentView else { return }
        let picker = NSSharingServicePicker(items:items)
        shares[id] = picker
        picker.show(relativeTo:CGRect(x:source.bounds.maxX-40,y:source.bounds.midY,width:20,height:20),of:source,preferredEdge:.minX)
    }
}
