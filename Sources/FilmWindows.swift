import AppKit
import SwiftUI

@MainActor
final class FilmWindows {
    let delivery:FilmDelivery
    private(set) var items = [URL:FilmWindow]()
    var visible = true
    var pending:Bool { items.values.contains { $0.doc.pending } }
    init(_ delivery:FilmDelivery) { self.delivery = delivery }
    func showIfOpen(_ file:URL,at time:Double? = nil) -> Bool {
        guard let window = items[file.standardizedFileURL] else { return false }
        if let time { window.doc.transport.seek(time) }
        if visible { delivery.center.bring(window.window) }
        return true
    }
    func edit(_ movie:FilmOpened,warning:String? = nil,at time:Double? = nil) async {
        let key = movie.file ?? movie.source.url.standardizedFileURL
        let version = await delivery.store.recentRevision(key,file:movie.file)
        guard !Task.isCancelled,!showIfOpen(key,at:time) else { return }
        let doc = FilmDocument(movie,delivery:delivery,revision:version)
        let entry = FilmWindow(doc)
        items[key] = entry
        entry.closed = { [weak self] in self?.items[key] = nil }
        doc.begin()
        if let time { doc.transport.seek(time) }
        if let warning { doc.note(warning,error:true) }
        if visible { delivery.center.bring(entry.window) }
    }
    func flush() async -> Bool {
        for editor in Array(items.values) where editor.doc.pending {
            guard await editor.doc.flush() else {
                if visible { delivery.center.bring(editor.window) }
                return false
            }
        }
        return true
    }
    func shutdown() {
        for item in Array(items.values) { item.dismiss() }
        items.removeAll()
    }
}

@MainActor
final class FilmWindow:NSObject,NSWindowDelegate {
    let doc:FilmDocument
    let window:NSWindow
    let id = UUID()
    var closed:()->Void = {}
    private var allowing = false
    private var closing = false
    private var refused = false
    private var listener:Any?

    init(_ doc:FilmDocument) {
        self.doc = doc
        let visible = FilmEditor(doc:doc).ignoresSafeArea(.container,edges:.top)
        window = StudioCenter.window(title:doc.filename+" — Notchly Studio",preferred:.init(width:1260,height:827),
                                      minimum:.init(width:788,height:546),content:visible)
        super.init()
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true;window.titleVisibility = .hidden
        window.appearance = NSAppearance(named:.darkAqua)
        window.backgroundColor = .init(white:0.075,alpha:1)
        window.representedURL = doc.original.file ?? doc.source.url
        window.delegate = self
        doc.presentDialog = { [weak window] dialog,receive in
            guard let window else { return }
            dialog.beginSheetModal(for:window) { response in
                if response == .OK,let url = dialog.url { receive(url) }
            }
        }
        doc.shareFile = { [weak self] file in
            guard let self else { return }
            self.doc.delivery.center.share([file],id:self.id,window:self.window)
        }
        listener = NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.leftMouseDown]) { [weak self] event in
            let handled:Bool = MainActor.assumeIsolated {
                if event.type == .leftMouseDown {
                    // A click beside a text gives the keys back to the film, otherwise Space types and ⌫ deletes letters.
                    if let self,event.window == self.window,let text = self.window.firstResponder as? NSTextView,
                       !text.convert(text.visibleRect,to:nil).contains(event.locationInWindow) { self.window.makeFirstResponder(nil) }
                    return false
                }
                guard let self,event.window == self.window,self.window.isKeyWindow,self.window.attachedSheet == nil,
                      !(self.window.firstResponder is NSTextView) else { return false }
                if event.isARepeat && ![123,124].contains(event.keyCode) { return false }
                return self.doc.handle(event)
            }
            return handled ? nil:event
        }
    }
    func windowShouldClose(_ sender:NSWindow) -> Bool {
        if allowing { return true }
        if closing { return false }
        if doc.busy {
            doc.note(tr("Дочекайся завершення або натисни Esc.","Wait for completion or press Esc.","Дождись завершения или нажми Esc."))
            return false
        }
        guard doc.dirty else { return true }
        closing = true
        doc.transport.stop()
        Task { @MainActor [weak self] in
            guard let self else { return }
            // The reason of a failure is on the screen. Whoever closes the window once more means it.
            if await doc.flush() || refused { dismiss() }
            else { closing = false;refused = true }
        }
        return false
    }
    func dismiss() { allowing = true;window.close() }
    func windowWillMiniaturize(_ notification:Notification) { doc.transport.stop() }
    func windowWillClose(_ notification:Notification) {
        if let listener { NSEvent.removeMonitor(listener);self.listener = nil }
        doc.close()
        doc.delivery.center.shares[id] = nil
        closed()
    }
}
