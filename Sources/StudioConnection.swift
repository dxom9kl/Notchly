import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension Hub {
    func combo(_ command:StudioCommand) -> KeyCombo {
        switch command {
        case .region:options.shots.area
        case .display:options.shots.screen
        case .recognition:options.shots.words
        default:studio.options.combo(command)
        }
    }
    func assign(_ next:KeyCombo,to command:StudioCommand) {
        for other in StudioCommand.allCases where next.isSet && command != other && combo(other) == next {
            assign(.none,to:other)
        }
        switch command {
        case .region:options.shots.area = next
        case .display:options.shots.screen = next
        case .recognition:options.shots.words = next
        default:studio.options.assign(next,to:command)
        }
    }
}

private final class StudioDelayPanel:NSPanel {
    override var canBecomeKey:Bool { true }
    var cancel:()->Void = {}
    override func keyDown(with event:NSEvent) {
        if event.keyCode == 53 { cancel() } else { super.keyDown(with:event) }
    }
}

@MainActor
final class StudioOperation {
    private var countdown:Task<Void,Never>?
    private var panel:StudioDelayPanel?
    var busy:Bool { panel != nil }
    var scrolling:StudioLongCapture?
    var thumbnails:StudioThumbnails?
    var cloud:CloudPresenter?
    var films:FilmStudio?
    var ignore:()->Set<CGWindowID> = { [] }

    func after(_ seconds:Int,title:String,perform:@escaping ()->Void) {
        if busy { stop();return }
        guard seconds > 0 else { perform();return }
        let rect = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame ?? .zero
        let frame = CGRect(x:rect.midX-133,y:rect.maxY-100,width:266,height:56)
        let panel = StudioDelayPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.cancel = { [weak self] in self?.stop() }
        panel.level = .floating;panel.backgroundColor = .clear;panel.isOpaque = false
        panel.hidesOnDeactivate = false;panel.animationBehavior = .none;panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        self.panel = panel
        countdown = Task { @MainActor [weak panel,weak self] in
            for tick in stride(from:min(60,seconds),through:1,by:-1) {
                guard !Task.isCancelled,let panel else { return }
                let view = HStack(spacing:12) {
                    ZStack {
                        Circle().stroke(.white.opacity(0.18),lineWidth:2)
                        Circle().trim(from:0,to:CGFloat(tick)/CGFloat(seconds)).stroke(obLilac,lineWidth:2)
                            .rotationEffect(.degrees(-90))
                        Text("\(tick)").bold().monospacedDigit()
                    }.frame(width:32,height:32)
                    Text(title).lineLimit(1).font(.system(size:13,weight:.semibold))
                    Spacer()
                    Button("esc") { [weak panel] in panel?.cancel() }.controlSize(.small)
                }.padding(.horizontal,14).frame(width:frame.width,height:frame.height)
                    .foregroundStyle(.white).environment(\.colorScheme,.dark)
                    .background(.black.opacity(0.94),in:Capsule()).overlay(Capsule().strokeBorder(.white.opacity(0.2)))
                panel.contentView = NSHostingView(rootView:view)
                if !panel.isVisible { panel.makeKeyAndOrderFront(nil) }
                do { try await Task.sleep(for:.seconds(1)) } catch { return }
            }
            guard !Task.isCancelled,let self else { return }
            panel?.orderOut(nil)
            do { try await Task.sleep(for:.milliseconds(70)) } catch { return }
            self.stop()
            perform()
        }
    }
    func stop() {
        countdown?.cancel();countdown = nil
        panel?.orderOut(nil);panel?.close();panel = nil
    }
    func shutdown() {
        stop()
        scrolling?.cancel();scrolling = nil;thumbnails?.shutdown();thumbnails = nil
        films?.shutdown();films = nil;cloud?.dismiss();cloud = nil
    }
}

extension IslandController {
    func connectStudio() {
        let hub = hub
        hub.shots.source.configured = ScreenShooter.freeze(without:cursor:desktop:)
        hub.dock.showStudio = { [weak self] in self?.collapse();self?.hub.studio.show() }
        hub.studio.openSettings = { [weak hub] in hub?.settingsPage = .shots;hub?.openSettings() }
        hub.studio.dockWindows = { [weak self] in
            guard let self,!self.hub.studio.options.flag("noDock") else { return [] }
            return dock.windowNumbers
        }
        hub.studio.askForCapture = { [weak self] in self?.performStudio($0,leaving:true) }
        hub.studio.folder = { [weak hub] in hub?.shots.folder ?? FileManager.default.urls(for:.picturesDirectory,in:.userDomainMask)[0] }
        hub.studio.copyText = { [weak hub] in hub?.clipboard.put(text:$0) }
        StudioCenter.dock = { [weak hub] in hub?.dock.reservedFrames[$0.dockKey] }
        hub.studio.wordsCopied = { [weak hub] words in
            hub?.shots.announce(.init(kind:.words,title:tr("Текст скопійовано","Text copied"),detail:words.replacingOccurrences(of:"\n",with:" ")))
        }
        hub.studio.onCopy = { [weak hub] in hub?.clipboard.recordedImage($0) }
        hub.studio.onSave = { [weak hub] in hub?.shots.register($0) }
        hub.studio.pin = { [weak hub] image in
            guard let screen = NSScreen.screens.first(where:{ $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
            let box = screen.visibleFrame,size = image.studioSize
            let ratio = min(1/screen.backingScaleFactor,box.width*0.65/size.width,box.height*0.65/size.height)
            let w = size.width*ratio,h = size.height*ratio
            hub?.pins.add(image,frame:CGRect(x:box.midX-w/2,y:box.midY-h/2,width:w,height:h))
        }
        studioOperation.films = FilmStudio(hub.studio)
        let thumbnails = StudioThumbnails(hub.studio)
        studioOperation.thumbnails = thumbnails
        let transfer = CloudPresenter(hub.studio.cloud)
        transfer.floor = { [weak hub] in hub?.dock.reservedFrames[$0.dockKey]?.maxY }
        studioOperation.cloud = transfer
        studioOperation.ignore = { [weak thumbnails,weak transfer] in
            var ids = thumbnails?.ids ?? []
            if let panel = transfer?.id { ids.insert(panel) }
            return ids
        }
        hub.pins.edit = { [weak hub] image in hub?.studio.edit(image,name:tr("Знімок","Screenshot"),scale:2) }
        hub.pins.save = { [weak hub] image in hub?.studio.export(.init(image:image,scale:2),ask:true) }
        hub.studio.showPreview = { [weak hub,weak thumbnails] _,output,file in
            guard let hub else { return }
            if hub.studio.options.flag("thumb.show") { thumbnails?.show(output,file);return }
            guard hub.options.shots.card else { return }
            let image = output.image
            let title = file == nil ? tr("Знімок скопійовано","Screenshot copied"):tr("Знімок збережено","Screenshot saved")
            hub.shots.announce(.init(title:title,detail:"\(image.width) × \(image.height)",image:Shots.small(image)))
        }
    }
    func performStudio(_ command:StudioCommand,leaving:Bool = false,target:String? = nil) {
        guard StudioCommand.capture.contains(command) || command.recording else {
            hub.studio.perform(command);return
        }
        if let scroll = studioOperation.scrolling { scroll.finish(copy:false);return }
        if studioOperation.films?.interrupt(command) == true { return }
        if studioOperation.busy { studioOperation.stop();return }
        let settings = hub.studio.options
        if hub.studio.library?.isVisible == true { hub.studio.library?.orderOut(nil) }
        let kind:CaptureKind = command == .display || command == .recordScreen ? .screen:command == .recognition ? .words:.area
        studioOperation.after(command.recording ? 0:settings.delay,title:command.title) { [weak self] in
            self?.freezeStudio(kind,command:command,leaving:leaving,target:target)
        }
    }
    func prepare(_ session:CaptureSession,for command:StudioCommand,target:String?) {
        let center = hub.studio
        guard command != .region || center.options.captureEditor else { return }
        let last = center.defaults.data(forKey:StudioLastArea.key).flatMap { try? JSONDecoder().decode(StudioLastArea.self,from:$0) }
        session.prepare(command,options:center.options,previous:last)
        session.failed = { [weak center] in center?.note($0) }
        session.selected = { [weak self,weak session] choice in
            if choice.isRegion,center.options.captureEditor,center.options.flag("region.inline",true) {
                // The picker still owns its panels here. Keep just the chosen
                // display's original pixels, even for an isolated window crop.
                let frozen = session?.views.first { $0.screen.display == choice.display }?.screen.image
                self?.received(choice,target:target,frozen:frozen)
            } else {
                Task { @MainActor in self?.received(choice,target:target) }
            }
        }
        session.onSizing = { [weak center] size in
            guard let center else { return }
            var next = center.options
            next.options["width"] = String(size.width);next.options["height"] = String(size.height)
            next.options["aspect"] = size.aspect;center.options = next
        }
    }

    private func received(_ selection:StudioSelection,target:String?,frozen:CGImage? = nil) {
        let center = hub.studio,prefs = center.options,shots = hub.options.shots
        let command = selection.command
        if !selection.multiple,command != .recordScreen,command != .display,selection.area != selection.display.local {
            let last = StudioLastArea(display:selection.display,area:selection.area)
            center.defaults.set(try? JSONEncoder().encode(last),forKey:StudioLastArea.key)
        }
        if command == .recognition {
            center.quickRead(selection.image,scale:selection.scale,target:target);return
        }
        if command == .scroll {
            guard let session = StudioLongCapture(selection,options:prefs) else {
                center.note(SurfaceError.scroll.localizedDescription);return
            }
            session.accessPaused = hub.inputSafety.gate.pausesAccessibility
            studioOperation.scrolling = session
            session.completion = { [weak self,weak center,scale=selection.scale] image,copy in
                self?.studioOperation.scrolling = nil
                guard let center,let image else { return }
                let scene = StudioSnapshot(page:.init(image.studioSize,scale:scale),source:.init(image:image),
                                           name:StudioCommand.scroll.title)
                if copy { center.finish(scene,save:false,copy:true) }
                else if shots.draws { center.edit(scene,capture:true).saves = shots.saves }
                else { center.finish(scene,save:shots.saves,copy:shots.copies) }
            }
            session.failed = { [weak self] message in
                self?.studioOperation.scrolling = nil
                self?.hub.studio.note(message)
            }
            session.begin();return
        }
        if command.recording {
            studioOperation.films?.start(selection);return
        }
        let app = prefs.showApp ? selection.sourceName:nil
        let name = (app?.isEmpty == false ? app:nil) ?? tr("Знімок","Screenshot")
        let scene = StudioSnapshot(page:.init(selection.image.studioSize,scale:selection.scale),
                                   source:.init(image:selection.image),name:name,wasWindow:selection.window != nil)
        if command == .quick {
            switch prefs.options["quick.action"] {
            case "copy":center.finish(scene,save:false,copy:true)
            case "save":center.finish(scene,save:true,copy:false)
            case "path":center.finish(scene,save:true,copy:false,path:true)
            case "none":break
            default:center.finish(scene,save:true,copy:true)
            }
            if prefs.flag("quick.edit") || prefs.options["quick.action"] == "none" { center.edit(scene,capture:true) }
        } else if shots.draws && prefs.captureEditor && command != .display {
            var placement:StudioRegionLayout?
            if let frozen,selection.isRegion,prefs.flag("region.inline",true),
               let screen = NSScreen.screens.first(where:{
                   ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == selection.display.number
               }),screen.frame == selection.display.frame {
                placement = StudioRegionLayout(screen:screen.frame,visible:StudioCenter.usableFrame(screen),
                                            selection:selection.screenFrame,dim:prefs.number("dim",0.42,0...0.92),
                                            frozen:frozen)
            }
            let editor = center.edit(scene,capture:true,placement:placement)
            editor.saves = shots.saves
            if placement != nil { editor.window.displayIfNeeded() }
        } else { center.finish(scene,save:shots.saves,copy:shots.copies) }
    }

    func acceptStudio(_ route:StudioRoute) {
        guard hub.studio.options.urls else { return }
        let title:String
        switch route {
        case .command(let action):title = action.title
        case .file(let path):title = path
        case .record(let id):title = StudioCommand.history.title+" · "+id.uuidString
        case .settings:title = tr("Налаштування","Settings")
        case .translate(let language):
            guard StudioLanguages.codes.contains(language) else { return }
            title = tr("Перекласти","Translate","Перевести")+" → "+StudioLanguages.name(language)
        }
        let alert = NSAlert()
        alert.messageText = tr("Виконати команду з посилання?","Run a command from a link?","Выполнить команду по ссылке?")
        alert.informativeText = title
        alert.addButton(withTitle:tr("Скасувати","Cancel"))
        alert.addButton(withTitle:tr("Продовжити","Continue","Продолжить"))
        NSApp.activate(ignoringOtherApps:true)
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        let center = hub.studio
        switch route {
        case .command(let command):performStudio(command,leaving:true)
        case .translate(let language):performStudio(.recognition,leaving:true,target:language)
        case .record(let id):
            Task {
                if let item = await center.vault.items().first(where:{ $0.id == id }) { center.openRecord(item) }
                else { center.note(tr("Запису вже немає.","Item no longer available.","Записи уже нет.")) }
            }
        case .file(let path):
            let file = URL(fileURLWithPath:path).standardizedFileURL
            let type = UTType(filenameExtension:file.pathExtension)
            guard type?.conforms(to:.image) == true || type?.conforms(to:.movie) == true ||
                  [StudioSnapshot.ext,"notchlyfilm"].contains(file.pathExtension.lowercased()),
                  (try? file.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true else {
                center.note(StudioFailure.input.localizedDescription);return
            }
            center.open(file)
        case .settings:center.openSettings()
        }
    }
}
