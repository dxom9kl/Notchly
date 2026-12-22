import AppKit
import SwiftUI
import Combine
import Carbon.HIToolbox

@MainActor
final class EdgePanel: NSPanel {
    weak var owner: IslandController?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown, let owner {
            if !owner.hub.open {
                owner.compactClick(event.locationInWindow.x - frame.width / 2)
                return
            }
            if event.type == .leftMouseDown {
                makeKey()
                owner.didInteract()
            }
        }
        if event.type == .keyDown && event.keyCode == 53 { owner?.collapse(); return }
        super.sendEvent(event)
    }
    override func cancelOperation(_ sender: Any?) { owner?.collapse() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            let actions = ["c":"copy:", "v":"paste:", "x":"cut:", "a":"selectAll:", "z":"undo:"]
            if let action = actions[event.charactersIgnoringModifiers ?? ""],
               NSApp.sendAction(NSSelectorFromString(action), to: nil, from: self) { return true }
            if event.charactersIgnoringModifiers == "o", owner?.hub.page == .music { owner?.hub.player.pickLocal(); return true }
            if event.charactersIgnoringModifiers == "," { owner?.hub.openSettings(); return true }
            if event.charactersIgnoringModifiers == "w" { owner?.collapse(); return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class DropSurface: NSView {
    weak var owner: IslandController?
    private var tracker: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracker { removeTrackingArea(tracker) }
        let area = NSTrackingArea(rect:.zero, options:[.activeAlways, .inVisibleRect, .mouseEnteredAndExited],owner:self,userInfo:nil)
        tracker = area
        addTrackingArea(area)
    }
    override func mouseEntered(with event: NSEvent) { owner?.hoverBegan() }
    override func mouseExited(with event: NSEvent) { owner?.hoverEnded() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSource == nil, sender.draggingPasteboard.canReadObject(forClasses:[NSURL.self],
            options:[.urlReadingFileURLsOnly:true]) else { return [] }
        owner?.dragBegan()
        return .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        owner?.hub.dropping == true ? .copy : []
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { owner?.dragEnded() }
    override func draggingEnded(_ sender: NSDraggingInfo) { owner?.dragEnded() }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { owner?.hub.dropping == true }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { owner?.dragEnded() }
        guard let urls = sender.draggingPasteboard.readObjects(forClasses:[NSURL.self],
            options: [.urlReadingFileURLsOnly:true]) as? [URL], !urls.isEmpty else { return false }
        owner?.drop(urls)
        return true
    }
}

@MainActor
final class IslandController: NSObject {
    let hub = Hub()
    let panel = EdgePanel(contentRect: NSRect(x:0,y:0,width:280,height:32),
                          styleMask: [.borderless,.nonactivatingPanel], backing:.buffered, defer:false)
    let surface = DropSurface()
    private lazy var settings = SettingsController(hub: hub)
    private var observations = Set<AnyCancellable>()
    private var tracking: Timer?
    private var resize: DispatchWorkItem?
    private var pendingShrink: DispatchWorkItem?
    private var hoverTask: DispatchWorkItem?
    private var cardTask: DispatchWorkItem?
    private var cardWaits = false
    private var clickMonitor: Any?
    private var holds = 0
    private var grace: TimeInterval = 0
    private var ignoreHover = false
    private var outsideSince: TimeInterval?
    private var lastMouseInside = false
    private var editing = false
    private var screenTop = CGPoint.zero
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    override init() {
        super.init()
        panel.owner = self
        surface.owner = self
        panel.title = "Notchly"
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        // Avoid the system shadow's light rim around a borderless panel.
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        panel.contentView = surface
        let host = NSHostingView(rootView: IslandRoot(hub:hub))
        host.sizingOptions = []
        host.frame = surface.bounds
        host.autoresizingMask = [.width,.height]
        surface.addSubview(host)
        surface.registerForDraggedTypes([.fileURL])
        hub.close = { [weak self] in self?.collapse() }
        hub.openSettings = { [weak self] in
            guard let self else { return }
            self.collapse()
            self.settings.show()
        }
        hub.$options.dropFirst().removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.applyPreferences() }
            .store(in: &observations)
        let nc = NotificationCenter.default
        nc.addObserver(self,selector:#selector(screenChanged),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        nc.addObserver(self,selector:#selector(holdChanged),name:.init("NotchlyHold"),object:nil)
        nc.addObserver(self,selector:#selector(editingBegan),name:.init("NotchlyKeyboard"),object:nil)
        nc.addObserver(self,selector:#selector(collapse),name:.init("NotchlyClose"),object:nil)
        nc.addObserver(self,selector:#selector(menuBegan),name:NSMenu.didBeginTrackingNotification,object:nil)
        nc.addObserver(self,selector:#selector(menuEnded),name:NSMenu.didEndTrackingNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector:#selector(wake),name:NSWorkspace.didWakeNotification,object:nil)
        hub.beforePageChange = { [weak self] next in
            guard let self else { return }
            self.editing = false
            let nextSize = self.hub.options.appearance.size(for: next)
            guard self.hub.open, nextSize != self.hub.largeSize else { return }
            self.prepareTransition(to: nextSize)
        }
        Publishers.Merge3(hub.shelf.objectWillChange, hub.player.objectWillChange, hub.airpods.objectWillChange)
            .throttle(for:.milliseconds(220),scheduler:RunLoop.main,latest:true)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.updateSize() }
            }.store(in:&observations)
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown]) { [weak self] _ in
            guard let self, self.hub.open, !self.hub.pinned, self.holds == 0,
                  !self.panel.frame.contains(NSEvent.mouseLocation), NSApp.modalWindow == nil else { return }
            self.collapse()
        }
        screenChanged()
        hub.airpods.announce = { [weak self] in self?.showCard() }
        hub.airpods.enabled = hub.options.compact.airpods
    }

    @objc func screenChanged() {
        pendingShrink?.cancel()
        pendingShrink = nil
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first else { return }
        let height = screen.safeAreaInsets.top
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea, height > 0 {
            screenTop = .init(x: (right.minX + left.maxX) / 2, y:screen.frame.maxY)
            hub.cameraWidth = min(280, max(120, right.minX - left.maxX))
            hub.cameraHeight = max(height,28)
        } else {
            screenTop = .init(x:screen.frame.midX,y:screen.frame.maxY)
            hub.cameraWidth = 0
            hub.cameraHeight = min(26, max(22, screen.frame.maxY - screen.visibleFrame.maxY))
        }
        updateSize()
        fit(hub.size)
        panel.orderFrontRegardless()
    }

    @objc private func wake() { screenChanged(); hub.player.refresh() }
    @objc private func menuBegan() { holds += 1 }
    @objc private func menuEnded() { holds = max(0,holds-1); didInteract() }
    @objc private func holdChanged(_ note: Notification) {
        if note.object as? Bool == true { menuBegan() } else { menuEnded() }
    }
    @objc private func editingBegan() {
        editing = true
        panel.makeKey()
    }

    private var reduceMotion: Bool {
        !hub.options.behavior.animations || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func applyPreferences() {
        if !hub.options.behavior.hover { hoverTask?.cancel() }
        hub.airpods.enabled = hub.options.compact.airpods
        updateSize()
        if hub.open || hub.card != nil {
            pendingShrink?.cancel()
            pendingShrink = nil
            fit(hub.size)
        }
    }

    private func updateSize() {
        let newWidth = hub.options.compact.width(camera: hub.cameraWidth, playing: hub.player.isPlaying,
                                                 listening: hub.airpods.pair != nil)
        if newWidth != hub.collapsedWidth {
            hub.collapsedWidth = newWidth
            if !hub.open && resize == nil { fit(hub.size) }
        }
    }

    private func fit(_ size: CGSize) {
        let frame = NSRect(x: (screenTop.x - size.width / 2).rounded(), y:screenTop.y-size.height,
                           width:size.width,height:size.height)
        guard frame != panel.frame else { return }
        panel.setFrame(frame,display:true,animate:false)
        // SwiftUI has to know the new size before an animation starts. Otherwise the black shape
        // begins at the corner of the bigger window instead of growing out of the notch.
        surface.layoutSubtreeIfNeeded()
    }

    // SwiftUI animates the black silhouette. Keep its transparent AppKit host big
    // enough for both endpoints so the bottom edge is never cut off mid-transition.
    private func prepareTransition(to size: CGSize) {
        pendingShrink?.cancel()
        pendingShrink = nil
        if size.height >= panel.frame.height || reduceMotion {
            fit(size)
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.hub.open, self.hub.largeSize == size else { return }
            self.fit(size)
            self.pendingShrink = nil
        }
        pendingShrink = work
        DispatchQueue.main.asyncAfter(deadline: .now() + SectionID.transitionDuration + 0.03, execute: work)
    }

    func hoverBegan() {
        guard !hub.open, !ignoreHover, resize == nil, hub.options.behavior.hover else { return }
        hoverTask?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !hub.open, !ignoreHover, containsMouse(), NSEvent.pressedMouseButtons == 0 else { return }
            expand(nil, for:0.36)
        }
        hoverTask = work
        DispatchQueue.main.asyncAfter(deadline:.now() + hub.options.behavior.openMS / 1000, execute:work)
    }

    func hoverEnded() { hoverTask?.cancel(); ignoreHover = false }

    func compactClick(_ offset: CGFloat) {
        let side = hub.cameraWidth / 2
        if hub.card != nil { expand(nil) }
        else if abs(offset) > side && hub.showsMusic { expand(.music) }
        // The charge takes the place of the number of files.
        else if offset > side && hub.shelf.count > 0 && hub.airpods.pair?.charge == nil { expand(.shelf) }
        else { expand(nil) }
    }

    /// Opens the charge card for a few seconds. It never covers an open panel.
    private func showCard() {
        guard let pair = hub.airpods.pair, let charge = pair.charge else { return }
        guard !hub.open, resize == nil else {
            // A reminder can wait until the panel closes. The news about a connection can't.
            cardWaits = charge.isLow
            return
        }
        cardWaits = false
        updateSize()
        let hovered = containsMouse()
        fit(hub.cardSize)
        hub.card = pair
        // The card may open under a mouse that is busy with the window below.
        if !hovered { ignoreHover = containsMouse() }
        panel.orderFrontRegardless()
        cardTask?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, hub.card != nil else { return }
            hub.card = nil
            shrink()
        }
        cardTask = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5, execute: work)
    }

    func didInteract() { grace = now + 0.4; outsideSince = nil }
    func dragBegan() { hub.dropping = true; if !hub.open { expand(nil) } }
    func dragEnded() { hub.dropping = false }
    func drop(_ urls: [URL]) { hub.shelf.add(urls); expand(.shelf,for:1.4) }
    func toggle() { if hub.open { collapse() } else { expand(nil,for:6) } }

    func expand(_ target: SectionID?, for seconds: TimeInterval = 0.8) {
        hoverTask?.cancel()
        cardTask?.cancel()
        resize?.cancel()
        resize = nil
        ignoreHover = false
        grace = now + seconds
        outsideSince = nil
        lastMouseInside = containsMouse()
        if let target = target ?? (hub.open ? nil : hub.options.behavior.startPage) { hub.go(target) }
        if !hub.open {
            fit(hub.largeSize)
            hub.card = nil
            hub.open = true
            hub.player.visible = true
            let timer = Timer(timeInterval:0.1,repeats:true) { [weak self] _ in
                MainActor.assumeIsolated { self?.monitor() }
            }
            timer.tolerance = 0.025
            tracking = timer
            RunLoop.main.add(timer, forMode:.common)
        }
        panel.orderFrontRegardless()
    }

    private func containsMouse() -> Bool {
        let mouse = NSEvent.mouseLocation
        return panel.frame.insetBy(dx:-1,dy:-1).contains(mouse)
    }

    private func monitor() {
        if containsMouse() {
            if !lastMouseInside { grace = min(grace,now + 0.4) }
            lastMouseInside = true
            outsideSince = nil
            return
        }
        lastMouseInside = false
        guard !hub.pinned, !hub.dropping, holds == 0, NSApp.modalWindow == nil, NSEvent.pressedMouseButtons == 0,
              !(editing && panel.isKeyWindow && panel.firstResponder is NSTextView) else {
            outsideSince = nil; return
        }
        if outsideSince == nil { outsideSince = now }
        if now > grace && now - (outsideSince ?? now) > hub.options.behavior.closeMS / 1000 { collapse() }
    }

    @objc func collapse() {
        guard hub.open else { return }
        pendingShrink?.cancel()
        pendingShrink = nil
        tracking?.invalidate()
        tracking = nil
        editing = false
        panel.makeFirstResponder(nil)
        if panel.isKeyWindow {
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
        hub.kit.dismiss()
        hub.player.visible = false
        hub.pinned = false
        hub.dropping = false
        updateSize()
        hub.open = false
        shrink()
    }

    /// The window waits until the black shape has become small.
    private func shrink() {
        ignoreHover = containsMouse()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !hub.open else { return }
            fit(hub.smallSize)
            resize = nil
            if !containsMouse() { ignoreHover = false }
            if cardWaits, hub.airpods.pair?.charge?.isLow == true { showCard() }
            cardWaits = false
        }
        resize = work
        DispatchQueue.main.asyncAfter(deadline:.now() + (reduceMotion ? 0 : 0.36), execute:work)
    }
}
