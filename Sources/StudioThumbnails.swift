import SwiftUI
import AppKit
import UniformTypeIdentifiers

@MainActor
final class StudioThumbnails {
    weak var center:StudioCenter?
    private(set) var floating = [StudioThumbnail]()
    private let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("Notchly-\(UUID().uuidString)",isDirectory:true)
    init(_ center:StudioCenter) { self.center = center }

    var ids:Set<CGWindowID> {
        Set(floating.compactMap { item in
            guard let panel = item.panel,panel.isVisible,panel.windowNumber > 0 else { return nil }
            return CGWindowID(panel.windowNumber)
        })
    }
    func show(_ output:StudioOutput,_ url:URL?) {
        guard let center,let screen = NSScreen.screens.first(where:{ $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let options = center.options
        let box = screen.visibleFrame
        let size = options.number("thumb.size",1,0.5...2)
        let h = CGFloat(138*size),w = max(144,CGFloat(202*size))
        let budget = 32_000_000
        var pixels = output.image.width*output.image.height
        let maximum = options.flag("thumb.stack",true) ? min(5,max(1,Int((box.height-26)/(h+12)))):1
        var remove = [StudioThumbnail]()
        for (i,item) in floating.enumerated() {
            pixels += item.output.image.width*item.output.image.height
            if i+1 >= maximum || pixels > budget || item.desktop != box { remove.append(item) }
        }
        for item in remove { dismiss(item,reflow:false) }
        let thumb = StudioThumbnail(output,file:url)
        thumb.owner = self;thumb.size = .init(width:w,height:h);thumb.desktop = box
        thumb.fit = options.flag("thumb.fit",true)
        thumb.corner = options.options["thumb.corner"] ?? "br"
        thumb.seconds = options.number("thumb.seconds",7,0...60)
        floating.insert(thumb,at:0)
        let target = Self.frame(thumb.size,screen:box,corner:thumb.corner,index:0)
        let panel = StudioFloatingPanel(frame:target,content:StudioThumbnailView(item:thumb),key:true)
        panel.isMovableByWindowBackground = false
        panel.keys = { [weak thumb] event in
            switch event.keyCode {
            case 53:thumb?.dismiss()
            case 49:thumb?.quickLook()
            case 8 where event.modifierFlags.contains(.command):thumb?.copy()
            case 36,76:thumb?.edit()
            default:return false
            }
            return true
        }
        thumb.panel = panel
        reflow()
        let animated = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animated {
            panel.alphaValue = 0
            panel.setFrameOrigin(.init(x:target.minX+(thumb.corner.hasSuffix("l") ? -22:22),y:target.minY))
        }
        panel.orderFrontRegardless()
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18;context.timingFunction = CAMediaTimingFunction(name:.easeOut)
                panel.animator().setFrame(target,display:true);panel.animator().alphaValue = 1
            }
        }
        thumb.schedule()
    }
    static func frame(_ size:CGSize,screen:CGRect,corner:String,index:Int) -> CGRect {
        let y = CGFloat(index)*(size.height+12)+15
        return CGRect(x:corner.hasSuffix("l") ? screen.minX+16:screen.maxX-size.width-16,
                      y:corner.hasPrefix("t") ? screen.maxY-y-size.height:screen.minY+y,width:size.width,height:size.height)
    }
    private func reflow() {
        var top:CGFloat = 0
        for thumb in floating {
            let corner = floating.first?.corner ?? "br"
            let box = Self.frame(thumb.size,screen:thumb.desktop,corner:corner,index:0)
                .offsetBy(dx:0,dy:corner.hasPrefix("t") ? -top:top)
            if !thumb.desktop.contains(box) { dismiss(thumb,reflow:false);continue }
            top += thumb.size.height+12
            guard let panel = thumb.panel else { continue }
            if !panel.isVisible || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { panel.setFrame(box,display:true) }
            else {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.18;context.timingFunction = CAMediaTimingFunction(name:.easeOut)
                    panel.animator().setFrame(box,display:true)
                }
            }
        }
    }
    func dismiss(_ item:StudioThumbnail,reflow:Bool = true) {
        floating.removeAll { $0 === item }
        item.timer?.cancel()
        item.panel?.remove()
        item.panel = nil
        center?.shares[item.id] = nil
        if reflow { self.reflow() }
    }
    func shutdown() {
        for item in floating { dismiss(item,reflow:false) }
        try? FileManager.default.removeItem(at:scratch)
    }
    func temporary(_ output:StudioOutput,then:@escaping (URL)->Void) {
        guard let center else { return }
        let path = scratch,id = UUID()
        center.fileJobs[id] = Task { @MainActor [weak center] in
            defer { center?.fileJobs[id] = nil }
            do {
                let url = try await Task.detached(priority:.userInitiated) {
                    try FileManager.default.createDirectory(at:path,withIntermediateDirectories:true,
                                                            attributes:[.posixPermissions:0o700])
                    let bytes = try output.encode(.png,quality:1)
                    return try StudioNaming.write(bytes,folder:path,stem:id.uuidString,ext:"png")
                }.value
                if !Task.isCancelled { then(url) }
            } catch { center?.report(error) }
        }
    }
}

@MainActor
final class StudioThumbnail:ObservableObject,Identifiable {
    let id = UUID()
    weak var owner:StudioThumbnails?
    @Published var output:StudioOutput
    @Published var file:URL?
    @Published var busy = false
    @Published var copied = false
    var size = CGSize(width:202,height:138)
    var desktop = CGRect.zero
    var seconds = 7.0
    var fit = true
    var corner = "br"
    var panel:StudioFloatingPanel?
    var timer:Task<Void,Never>?
    var hovered = false
    var center:StudioCenter? { owner?.center }

    init(_ output:StudioOutput,file:URL?) { self.output = output;self.file = file }
    func schedule() {
        timer?.cancel();timer = nil
        guard seconds > 0,!busy,!hovered else { return }
        timer = Task { @MainActor [weak self,seconds] in
            do { try await Task.sleep(for:.seconds(seconds)) } catch { return }
            self?.dismiss()
        }
    }
    func dismiss() { owner?.dismiss(self) }
    func hover(_ on:Bool) { hovered = on;schedule() }
    func edit() {
        center?.edit(output.image,name:file?.deletingPathExtension().lastPathComponent ?? tr("Знімок","Screenshot"),scale:output.scale,capture:true)
        dismiss()
    }
    func pin() { center?.pin(output.image);dismiss() }
    func read() { center?.quickRead(output.image,scale:output.scale) }
    func share() {
        guard let panel else { return }
        center?.share([NSImage(cgImage:output.image,size:output.image.studioSize)],id:id,window:panel)
    }
    func quickLook() {
        if let file { center?.preview(file) }
        else { owner?.temporary(output) { [weak center] in center?.preview($0) } }
    }
    func openWith(_ application:URL) {
        func open(_ url:URL) {
            NSWorkspace.shared.open([url],withApplicationAt:application,configuration:NSWorkspace.OpenConfiguration())
        }
        if let file { open(file) }
        else { owner?.temporary(output,then:open) }
    }
    var drag:NSItemProvider {
        if let file { return NSItemProvider(object:file as NSURL) }
        let provider = NSItemProvider()
        provider.suggestedName = tr("Знімок","Screenshot")+".png"
        provider.registerDataRepresentation(forTypeIdentifier:UTType.png.identifier,visibility:.all) { [output] provide in
            DispatchQueue.global(qos:.userInitiated).async {
                do { provide(try output.encode(.png,quality:1),nil) }
                catch { provide(nil,error) }
            }
            return nil
        }
        return provider
    }
    func copy() {
        guard let center,!busy else { return }
        center.deliveryCounter &+= 1
        let order = center.deliveryCounter,prefs = center.options,id = id
        busy = true;schedule()
        center.fileJobs[id] = Task { @MainActor [weak center,output] in
            defer { busy = false;schedule();center?.fileJobs[id] = nil }
            do {
                let clip = try await Task.detached(priority:.userInitiated) {
                    try output.clipboard(prefs.format,quality:prefs.quality,compatibility:prefs.compatible)
                }.value
                guard let center,order == center.deliveryCounter,clip.place(on:center.pasteboard) else { return }
                center.onCopy(clip.png)
                copied = true
            } catch { center?.report(error) }
        }
    }
    func save(ask:Bool) {
        guard let center,!busy else { return }
        center.export(output,ask:ask) { [weak self] file in self?.file = file }
    }
    func trash() {
        guard let file else { dismiss();return }
        timer?.cancel()
        let alert = NSAlert()
        alert.messageText = tr("Перемістити файл у Смітник?","Move file to Trash?","Переместить файл в корзину?")
        alert.informativeText = file.path
        alert.addButton(withTitle:tr("Скасувати","Cancel"));alert.addButton(withTitle:tr("До Смітника","Move to Trash"))
        guard alert.runModal() == .alertSecondButtonReturn else { schedule();return }
        do { try FileManager.default.trashItem(at:file,resultingItemURL:nil);dismiss() }
        catch { center?.report(error);schedule() }
    }
    func change(_ turns:Int = 0,flipX:Bool = false,flipY:Bool = false) {
        guard !busy else { return }
        busy = true;schedule()
        Task { @MainActor [weak self,output] in
            let transformed = await Task.detached(priority:.userInitiated) {
                var page = StudioPage(output.image.studioSize,scale:output.scale)
                page.turns = (turns+4)%4;page.flipX = flipX;page.flipY = flipY
                return StudioCanvas(image:output.image).render(page)
            }.value
            guard let self else { return }
            if let transformed {
                self.output = .init(image:transformed,scale:output.scale)
                file = nil;copied = false
            }
            busy = false;schedule()
        }
    }
}

extension StudioCenter {
    func export(_ output:StudioOutput,ask:Bool,complete:@escaping (URL)->Void = { _ in }) {
        let prefs = options,dir = folder(),id = UUID()
        let name = StudioNaming.base(prefs.stillName,name:tr("Знімок","Screenshot"),size:output.image.studioSize)
        func write(_ destination:URL?) {
            fileJobs[id] = Task { @MainActor [weak self] in
                defer { self?.fileJobs[id] = nil }
                do {
                    let file = try await Task.detached(priority:.userInitiated) {
                        let data = try output.encode(prefs.format,quality:prefs.quality)
                        if let destination { try data.write(to:destination,options:.atomic);return destination }
                        return try StudioNaming.write(data,folder:dir,stem:name,ext:prefs.format.ext)
                    }.value
                    guard let self else { return }
                    onSave(file);complete(file)
                    if prefs.copyPath { copyText(file.path) }
                } catch { self?.report(error) }
            }
        }
        if ask {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [prefs.format.type]
            panel.directoryURL = dir;panel.nameFieldStringValue = name+"."+prefs.format.ext
            NSApp.activate(ignoringOtherApps:true)
            panel.begin { result in if result == .OK,let url = panel.url { write(url) } }
        } else { write(nil) }
    }
}
