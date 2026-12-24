import AppKit
import SwiftUI
import AVFoundation
import Carbon.HIToolbox

/// One operation owns the stream and floating controls from confirmation until
/// the writer is closed. A second capture shortcut stops the current recording.
@MainActor
final class FilmRecorder:NSObject {
    let panel:FilmControls
    private let area:FilmArea
    private let store:FilmStore
    private var selection:StudioSelection?
    private let display:StudioDisplay
    private var capture:FilmCapture?
    private var controls:StudioFloatingPanel?
    private var outline:StudioFloatingPanel?
    private var camera:StudioFloatingPanel?
    private var tray:NSStatusItem?
    private var operation:Task<Void,Never>?
    private var update:Task<Void,Never>?
    private var sampler:Timer?
    private var monitor:Any?
    private var safety:[NSObjectProtocol] = []
    private var lastIssue:Error?
    private var ready = false
    private var done = false
    private var lastFreeCheck = 0.0
    private var began = 0.0
    private var hideWhenVisible = false
    private var wasPressed = false
    private var primary:URL?
    private var awake:NSObjectProtocol?
    var completion:(FilmRaw?,FilmSession,Error?)->Void = { _,_,_ in }
    var presentWindows = true
    var visible:()->Set<CGWindowID> = { [] }

    init(_ choice:StudioSelection,options:StudioOptions,store:FilmStore) {
        self.store = store;selection = choice;area = FilmArea(frame:choice.screenFrame);display = choice.display
        panel = FilmControls(FilmSession(options,pixels:choice.image.studioSize,gif:choice.command == .gif))
        super.init()
        panel.start = { [weak self] in self?.start() }
        panel.cancel = { [weak self] in self?.cancel() }
        panel.pause = { [weak self] in self?.togglePause() }
        panel.stop = { [weak self] in self?.stop() }
        panel.hide = { [weak self] in self?.hideTimer() }
        panel.discover = { [weak self] camera in self?.listDevices(camera) }
    }
    var working:Bool { !done && panel.phase != .setup }
    private var screen:CGRect {
        NSScreen.screens.first(where:{ $0.frame == display.frame })?.visibleFrame ?? display.frame
    }
    private func frame(_ size:CGSize) -> CGRect {
        StudioPlacement.controls(size,near:area.frame,on:screen,preferRight:false)
    }

    func prepare() {
        guard !done,controls == nil,panel.phase == .setup else { return }
        guard let selection,!selection.multiple,panel.options.plan.valid else {
            complete(nil,error:SurfaceError.small);return
        }
        let window = StudioFloatingPanel(frame:frame(FilmPreparation.size),content:FilmPreparation(panel:panel),key:true)
        window.keys = { [weak self] event in
            guard event.keyCode == 53 else { return false }
            self?.cancel();return true
        }
        controls = window
        let border = StudioFloatingPanel.border(area.frame,color:.white.opacity(0.92))
        outline = border
        if presentWindows { border.orderFrontRegardless();window.makeKeyAndOrderFront(nil) }
    }
    private func listDevices(_ camera:Bool) {
        guard presentWindows,panel.devicesLoaded.insert(camera).inserted else { return }
        Task { @MainActor [weak panel] in
            let entries = await Task.detached(priority:.utility) {
                FilmDevice.list(camera ? .video:.audio).map { FilmDeviceChoice(id:$0.0,name:$0.1) }
            }.value
            if camera { panel?.cameras = entries }
            else { panel?.microphones = entries }
        }
    }
    private func timerWindow(activating:Bool) {
        controls?.remove()
        let hud = StudioFloatingPanel(frame:frame(FilmTransportHUD.size),content:FilmTransportHUD(panel:panel),key:activating)
        hud.keys = { [weak self] event in
            guard event.keyCode == 53,self?.panel.canCancel == true else { return false }
            self?.cancel();return true
        }
        controls = hud
        if presentWindows {
            if activating { hud.makeKeyAndOrderFront(nil) } else { hud.orderFrontRegardless() }
        }
    }
    private var stopReachable:Bool {
        guard let tray,let button = tray.button,let window = button.window,
              let screen = window.screen,screen.frame == display.frame else { return false }
        let frame = window.convertToScreen(button.convert(button.bounds,to:nil))
        return FilmStopAccess(itemVisible:tray.isVisible && !button.isHiddenOrHasHiddenAncestor && button.isEnabled,
                              windowVisible:window.isVisible && window.alphaValue > 0.5,
                              onScreen:window.occlusionState.contains(.visible),button:frame,screen:screen.frame,
                              menuAreas:[screen.auxiliaryTopLeftArea,screen.auxiliaryTopRightArea].compactMap { $0 }).reachable
    }
    private func updateStopAccess() {
        let visible = stopReachable
        if panel.canMinimize != visible { panel.canMinimize = visible }
        if !visible,controls?.isVisible == false { controls?.orderFrontRegardless() }
    }
    private func hideTimer() {
        guard panel.live else { return }
        updateStopAccess()
        if panel.canMinimize { controls?.orderOut(nil) }
    }
    private func showTray() {
        let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        tray = item
        if let button = item.button {
            button.toolTip = tr("Зупинити запис Notchly","Stop Notchly recording","Остановить запись Notchly")
            button.target = self;button.action = #selector(trayStop(_:))
            button.sendAction(on:[.leftMouseUp,.rightMouseUp])
            let image = NSImage(systemSymbolName:"stop.circle.fill",accessibilityDescription:button.toolTip)?
                .withSymbolConfiguration(.init(pointSize:16,weight:.medium))
            button.image = image;button.contentTintColor = .systemRed
        }
    }
    @objc private func trayStop(_ sender:NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp { controls?.orderFrontRegardless() }
        else { stop() }
    }
    private func addCamera(_ capture:FilmCapture) {
        let opts = panel.options
        guard opts.plan.camera else { return }
        let rect = area.camera(opts.corner,size:opts.cameraEdge)
        let window = StudioFloatingPanel(frame:rect,content:Color.clear)
        window.isMovableByWindowBackground = false
        let view = FilmCamera(session:capture.previewSession,area:area,circle:opts.round)
        view.frame = .init(origin:.zero,size:rect.size)
        view.autoresizingMask = [.width,.height]
        view.moved = { [weak capture] hint in capture?.sample(point:nil,down:false,lens:hint) }
        window.contentView = view;camera = window
        window.orderFrontRegardless()
        capture.sample(point:nil,down:false,lens:view.current)
        if controls?.isVisible == true { controls?.orderFrontRegardless() }
    }

    private func start() {
        guard !done,panel.phase == .setup,presentWindows,panel.options.plan.valid else { return }
        if panel.options.shortcuts && !AXIsProcessTrusted() {
            let alert = NSAlert()
            alert.messageText = tr("Дозволь універсальний доступ для підказок клавіш",
                                   "Allow Accessibility for shortcut labels",
                                   "Для подсказок клавиш нужен Универсальный доступ")
            alert.informativeText = tr("Можна записати відео без комбінацій клавіш.",
                                       "You can record without shortcut labels.",
                                       "Можно записать видео без сочетаний клавиш.")
            alert.addButton(withTitle:tr("Без підказок","Skip shortcuts","Без подсказок"))
            alert.addButton(withTitle:tr("Скасувати","Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn,!done else { return }
            panel.options.shortcuts = false
        }
        panel.phase = .consent
        // Also handle sleep and a disappearing display during consent,
        // the countdown and stream startup, before the first frame exists.
        observe()
        // Nobody touches the mouse during a long recording, and a sleeping display ends it.
        awake = ProcessInfo.processInfo.beginActivity(options:[.idleDisplaySleepDisabled,.userInitiated],reason:"Screen recording")
        timerWindow(activating:true)
        let settings = panel.options
        operation = Task { @MainActor [self] in
            do {
                let file = try await store.recording()
                guard FilmSession.space(at:file) else { throw FilmError.lowDisk }
                primary = file
                try Task.checkCancellation()
                try await FilmDevice.access(settings.plan)
                try Task.checkCancellation()
                for n in stride(from:settings.count,through:1,by:-1) {
                    try Task.checkCancellation()
                    panel.phase = .delay(n)
                    try await Task.sleep(for:.seconds(1))
                }
                try Task.checkCancellation()
                panel.phase = .opening
                let surface = try await surface()
                selection = nil
                try Task.checkCancellation()
                let source = try FilmCapture(plan:settings.plan,file:file,microphoneLost:{ [weak self] in
                    Task { @MainActor [weak self] in self?.microphoneLost() }
                }) { [weak self] problem in
                    Task { @MainActor [weak self] in self?.failed(problem) }
                }
                capture = source
                try await source.start(on:surface)
                try Task.checkCancellation()
                if let lastIssue { throw lastIssue }
                ready = true
                panel.phase = .live
                began = FilmLiveWriter.hostTime()
                hideWhenVisible = !settings.hud && panel.warning == nil
                outline?.remove();outline = nil
                if settings.hud {
                    let edge = StudioFloatingPanel.border(area.frame,color:Color(red:1,green:0.34,blue:0.39))
                    outline = edge;edge.orderFrontRegardless()
                }
                timerWindow(activating:false)
                showTray();addCamera(source)
                updateStopAccess()
                sampleInputs()
                runClock(source)
                operation = nil
            } catch {
                await capture?.cancel()
                complete(nil,error:lastIssue ?? (error is CancellationError ? nil:error))
            }
        }
    }
    private func surface() async throws -> StudioSurface {
        guard let selection else { throw SurfaceError.changed }
        return try await StudioSurface.open(selection,keeping:visible())
    }
    private func observe() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification,NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.screensDidSleepNotification] {
            safety.append(workspace.addObserver(forName:name,object:nil,queue:.main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stop() }
            })
        }
        safety.append(NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,
                                                               object:nil,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let display = self.display
                let valid = NSScreen.screens.contains { screen in
                    screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID == display.number &&
                    screen.frame == display.frame && abs(screen.backingScaleFactor-display.scale)<0.02
                }
                if !valid { self.failed(SurfaceError.changed) }
            }
        })
    }
    private func sampleInputs() {
        guard let capture,panel.phase == .live else { return }
        let config = panel.options
        if config.shortcuts && monitor == nil && AXIsProcessTrusted(),
           NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.systempreferences").isEmpty {
            monitor = NSEvent.addGlobalMonitorForEvents(matching:.keyDown) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self,self.monitor != nil,
                          let text = self.panel.shortcut(key:event.keyCode,flags:event.modifierFlags,
                                                          secure:IsSecureEventInputEnabled(),repeatKey:event.isARepeat) else { return }
                    self.capture?.label(text)
                }
            }
        }
        guard (config.pointer || config.clicks || config.plan.camera),sampler == nil else { return }
        let interval = 1/Double(min(60,max(30,config.plan.fps)))
        let poll = Timer(timeInterval:interval,repeats:true) { [weak self,weak capture] _ in
            MainActor.assumeIsolated {
                guard let self,let capture,self.panel.phase == .live else { return }
                let press = config.clicks && NSEvent.pressedMouseButtons & 3 != 0
                let point = config.pointer || press || self.wasPressed ? self.area.point(NSEvent.mouseLocation):nil
                self.wasPressed = press
                // Record the initial pose even if the first screen sample was late.
                let lens = self.panel.elapsed < 1 ? (self.camera?.contentView as? FilmCamera)?.current:nil
                if let point { capture.sample(point:point,down:press,lens:lens) }
                else if let lens { capture.sample(point:nil,down:false,lens:lens) }
            }
        }
        poll.tolerance = interval*0.15
        sampler = poll;RunLoop.main.add(poll,forMode:.common);poll.fire()
    }
    func stopShortcutLabels() {
        guard panel.phase != .setup else { return }
        if panel.options.shortcuts { panel.options.shortcuts = false }
        removeKeyMonitor()
    }
    private func removeKeyMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor);self.monitor = nil }
    }
    private func unsample() {
        sampler?.invalidate();sampler = nil
        removeKeyMonitor()
        wasPressed = false
    }

    private func runClock(_ source:FilmCapture) {
        update = Task { @MainActor [weak self,weak source] in
            while !Task.isCancelled {
                do { try await Task.sleep(for:.milliseconds(215)) } catch { return }
                guard let self,let source,panel.live else { return }
                let status = await source.progress()
                guard panel.live else { return }
                let now = FilmLiveWriter.hostTime()
                if status.frames == 0 && now-began>8 { failed(FilmError.empty);return }
                panel.elapsed = status.elapsed;panel.dropped = status.dropped
                if now-lastFreeCheck>2 {
                    lastFreeCheck = now
                    if let primary,!FilmSession.space(at:primary) { failed(FilmError.lowDisk);return }
                    if monitor != nil && !AXIsProcessTrusted() { stopShortcutLabels() }
                }
                updateStopAccess()
                if hideWhenVisible && now-began>1.2 { hideWhenVisible = false;hideTimer() }
            }
        }
    }
    private func microphoneLost() {
        guard !done else { return }
        hideWhenVisible = false
        panel.warning = tr("Мікрофон від’єднано. Запис екрана триває.",
                           "Microphone disconnected. Screen recording continues.",
                           "Микрофон отключился. Запись экрана продолжается.")
        if panel.live { controls?.orderFrontRegardless() }
    }
    private func failed(_ error:Error) {
        if lastIssue == nil { lastIssue = error }
        if ready || error is SurfaceError { stop() }
    }
    func togglePause() {
        guard panel.live,let capture else { return }
        let pause = panel.phase == .live
        capture.pause(pause)
        panel.phase = pause ? .paused:.live
        tray?.button?.contentTintColor = pause ? .systemOrange:.systemRed
        if pause { unsample() }
        else {
            capture.sample(point:nil,down:false,lens:(camera?.contentView as? FilmCamera)?.current)
            sampleInputs()
        }
    }
    private func teardown() {
        unsample()
        for event in safety {
            NSWorkspace.shared.notificationCenter.removeObserver(event)
            NotificationCenter.default.removeObserver(event)
        }
        safety.removeAll()
        if let awake { ProcessInfo.processInfo.endActivity(awake);self.awake = nil }
        update?.cancel();update = nil
        if let tray { NSStatusBar.system.removeStatusItem(tray);self.tray = nil }
        (camera?.contentView as? FilmCamera)?.disconnect()
        camera?.remove();camera = nil
        outline?.remove();outline = nil
    }
    func cancel() { stop() }
    func stop() {
        guard !done else { return }
        switch panel.phase.stop {
        case .close:
            complete(nil,error:nil)
            return
        case .cancelStart:
            panel.phase = .finishing
            operation?.cancel()
            return
        case .ignore: return
        case .finish: break
        }
        guard ready,let capture else { return }
        ready = false
        panel.phase = .finishing
        teardown()
        controls?.orderFrontRegardless()
        operation = Task { @MainActor [self] in
            do {
                let raw = try await capture.end()
                complete(raw,error:lastIssue)
            } catch { complete(nil,error:lastIssue ?? error) }
        }
    }
    private func complete(_ raw:FilmRaw?,error:Error?) {
        guard !done else { return }
        done = true
        teardown()
        controls?.remove();controls = nil
        capture = nil;selection = nil;operation = nil
        completion(raw,panel.options,error)
    }
}
