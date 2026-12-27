import AppKit
import SwiftUI
import Combine
import Carbon.HIToolbox

@MainActor
final class EdgePanel: GlassPanel {
    weak var owner: IslandController?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown, let owner {
            if event.type == .rightMouseDown, owner.hub.options.menuBar.hidesIcons, !owner.hub.open || event.locationInWindow.y > frame.height - owner.hub.cameraHeight {
                owner.hub.showAppPopup()
                return
            }
            if !owner.hub.open {
                if owner.hub.card?.kind == .question, event.locationInWindow.y < frame.height - owner.hub.cameraHeight {
                    // The compact question has real navigation and open buttons.
                    super.sendEvent(event)
                    return
                }
                owner.compactClick(event.locationInWindow.x - frame.width / 2)
                return
            }
            if event.type == .leftMouseDown {
                makeKey()
                owner.hub.keys.rest()
                owner.didInteract()
            }
        }
        if event.type == .mouseMoved, let owner, !owner.hub.open, owner.hub.card?.kind == .question,
           event.locationInWindow.y >= frame.height - owner.hub.cameraHeight {
            owner.switchHoveredAgent(event.locationInWindow.x - frame.width / 2)
        }
        if event.type == .keyDown && event.keyCode == 53 { owner?.collapse(); return }
        if event.type == .keyDown, owner?.typed(event) == true { return }
        if event.type == .scrollWheel, owner?.scrolled(event) == true { return }
        super.sendEvent(event)
    }
    /// Gives the lists what they had to wait for.
    func scroll(_ event: NSEvent) { super.sendEvent(event) }
    override func cancelOperation(_ sender: Any?) { owner?.collapse() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // The arrows carry flags of their own, and a Ukrainian keyboard has Latin letters only together with ⌘.
        if event.type == .keyDown, event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command {
            let key = event.characters(byApplyingModifiers: .command) ?? ""
            let actions = ["c":"copy:", "v":"paste:", "x":"cut:", "a":"selectAll:", "z":"undo:"]
            if let action = actions[key], NSApp.sendAction(NSSelectorFromString(action), to: nil, from: self) { return true }
            // Without a text field in the way, copied files go to the shelf from every page.
            if key == "v", let hub = owner?.hub, hub.open { hub.go(.shelf); hub.shelf.paste(); return true }
            if key == "o", owner?.hub.page == .music { owner?.hub.player.pickLocal(); return true }
            if key == "," { owner?.hub.openSettings(); return true }
            if key == "w" { owner?.collapse(); return true }
            if owner?.commanded(event, key) == true { return true }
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
        // The empty room around an open panel doesn't count.
        let room = owner?.room ?? 0
        let shape = NSRect(x: room, y: room, width: max(0, bounds.width - 2 * room), height: max(0, bounds.height - room))
        guard tracker?.rect != shape else { return }
        let area = NSTrackingArea(rect: shape, options: [.activeAlways, .mouseEnteredAndExited], owner: self, userInfo: nil)
        let previous = tracker
        tracker = area
        if let previous { removeTrackingArea(previous) }
        addTrackingArea(area)
    }
    override func mouseEntered(with event: NSEvent) { owner?.hoverBegan() }
    override func mouseExited(with event: NSEvent) {
        // A download can widen the notch under a stationary pointer. An exit
        // from the replaced area must not restart that pointer's tap or delay.
        if let tracker, event.trackingArea !== tracker, let window,
           tracker.rect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) { return }
        owner?.hoverEnded()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSource == nil || sender.draggingSource is FileGripView, sender.draggingPasteboard.canReadObject(forClasses:[NSURL.self],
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
        guard let owner else { return false }
        if let source = sender.draggingSource as? FileGripView {
            source.sendToShelf(urls, owner: owner)
        } else {
            owner.drop(urls) { _ in }
        }
        return true
    }
}

@MainActor
final class IslandController: NSObject {
    let hub = Hub()
    let panel = EdgePanel(contentRect: NSRect(x:0,y:0,width:280,height:32),
                          styleMask: [.borderless,.nonactivatingPanel], backing:.buffered, defer:false)
    let surface = DropSurface()
    private lazy var bottom = BottomIndicators(hub: hub)
    lazy var dock = DockController(hub: hub)
    let bubble = BubbleController()
    private lazy var settings = SettingsController(hub: hub)
    private(set) var session: CaptureSession?
    private var freezing = false
    let studioOperation = StudioOperation()
    private let guide = AccessibilityGuide()
    private var observations = Set<AnyCancellable>()
    private var tracking: Timer?
    private var coverage: (window:Int, time:TimeInterval, frames:[CGRect])?
    private var prefetch: Task<Void,Never>?
    private var resize: DispatchWorkItem?
    private var pendingShrink: DispatchWorkItem?
    private var settling: DispatchWorkItem?
    private let hover = NotchHover { Haptics.tap() }
    private var cardTask: DispatchWorkItem?
    private var questionExit: DispatchWorkItem?
    private var demonstration: Task<Void, Never>?
    private var knownFrames = [NSRect]()
    private var lastAgentSound = -Double.infinity
    private var completions: [Agent: Task<Void, Never>] = [:]
    private var inputListener: NSObjectProtocol?
    private var lastInput: String?
    private var clickMonitor: Any?
    private var holds = 0
    private var pauses = Set<Notification.Name>()
    private var grace: TimeInterval = 0
    private var ignoreHover = false
    private var outsideSince: TimeInterval?
    private var lastMouseInside = false
    private var editing = false
    private var screenTop = CGPoint.zero
    private var notchScreenKey:String?
    private var swipe = SwipeReader()
    private var waiting: [NSEvent] = []
    /// Where the panel was before it became smaller under a resting mouse. As long as the mouse stays there, it counts as inside.
    private var before: [NSRect] = []
    private let catcher = NSView()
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
        catcher.wantsLayer = true
        catcher.layer?.backgroundColor = NSColor.black.withAlphaComponent(GlassPanel.trace).cgColor
        catcher.isHidden = true
        surface.addSubview(catcher, positioned: .below, relativeTo: host)
        surface.registerForDraggedTypes([.fileURL])
        hub.close = { [weak self] in self?.collapse() }
        hub.tray.close = { [weak self] in self?.collapse() }
        hub.keys.turned(to: hub.page.rawValue)
        hub.keys.turnPage = { [weak self] in self?.hub.turn($0) }
        hub.keys.playPause = { [weak self] in self?.hub.player.toggle() }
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
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            workspace.addObserver(self, selector: #selector(invalidateCoverage), name: name, object: nil)
        }
        hub.$pinned.removeDuplicates().dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateTracking() }.store(in: &observations)
        for event in [NSWorkspace.didWakeNotification,NSWorkspace.screensDidWakeNotification,NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(wake), name: event, object: nil)
        }
        for event in [NSWorkspace.willSleepNotification,NSWorkspace.screensDidSleepNotification,NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(self, selector: #selector(rest), name: event, object: nil)
        }
        hub.beforeResize = { [weak self] size in
            guard let self else { return }
            self.editing = false
            guard self.hub.open, size != self.hub.largeSize else { return }
            self.lookBehind(size)
            self.prepareTransition(to: size)
        }
        // Elapsed playback time, file sizes and download progress never change the window's width.
        let playback = hub.player.$isPlaying.combineLatest(hub.player.$pauseVisible)
            .map { $0 || $1 }.removeDuplicates()
        playback.combineLatest(hub.airpods.$pair.map { $0 != nil }.removeDuplicates())
            .dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateSize() }.store(in: &observations)
        hub.downloads.$items.map(\.isEmpty).removeDuplicates().dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateSize()
                self?.updateIdlePanel()
            }.store(in: &observations)
        let activity = AgentActivityMonitor.shared
        bottom.openPage = { [weak self] page in self?.expand(page,for:6) }
        bottom.openAgents = { [weak self] in
            guard let self else { return }
            if hub.options.tabs.hidden.contains(.agents) { hub.showActivity() }
            // The mouse is at the other end of the screen and needs a moment to get here.
            else { expand(.agents, for: 6) }
        }
        hub.relay.$badge.removeDuplicates().sink { [weak self] badge in
            self?.changeActivity { $0.client = badge }
        }.store(in:&observations)
        hub.relay.onDone = { [weak self] in
            guard let self,hub.options.agents.completionSound else { return }
            playAgentAlert()
        }
        activity.$snapshot.sink { [weak self] in self?.refreshActivity($0) }.store(in: &observations)
        hub.questionPolicyChanged = { [weak self] in
            guard let self else { return }
            demonstration?.cancel()
            demonstration = nil
            questionExit?.cancel()
            hover.cancel()
            if hub.card?.kind == .question { hideCard() }
            if bottom.card?.kind == .question { bottom.dismiss(immediate:true) }
            // The example that was shown until now belongs to no session, so nobody else would take its mark away.
            refreshActivity(AgentActivityMonitor.shared.snapshot)
            bottom.refresh()
        }
        hub.previewQuestion = { [weak self] in self?.previewQuestion() }
        activity.onFinished = { [weak self] in self?.finished($0) }
        activity.onQuestion = { [weak self] in
            guard let self,hub.options.agents.questionSound,hub.options.agents.questions != .off else { return }
            playAgentAlert()
        }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown]) { [weak self] _ in
            guard let self, self.hub.open, !self.hub.pinned, self.holds == 0,
                  !self.containsMouse(), NSApp.modalWindow == nil else { return }
            self.collapse()
        }
        screenChanged()
        hub.showCard = { [weak self] in self?.show($0) }
        hub.shots.announce = { [weak self] in self?.show(.shot($0)) }
        hub.shots.copyPicture = { [weak self] in self?.hub.clipboard.put(picture: $0) }
        hub.shots.copyWords = { [weak self] in self?.hub.clipboard.put(text: $0) }
        hub.shots.capture = { [weak self] in self?.capture($0, leaving: true) }
        hub.shots.edit = { [weak self] in self?.edit($0) }
        hub.shots.pinUp = { [weak self] in self?.hub.pins.add($0, frame: $1) }
        hub.pins.copy = { [weak self] in self?.hub.shots.copy($0) }
        hub.shots.ask = { [weak self] in self?.askForScreen() }
        connectStudio()
        hub.airpods.announce = { [weak self] in self?.showAirPods() }
        hub.power.announce = { [weak self] in self?.show(.power($0)) }
        hub.power.$state.dropFirst().sink { [weak self] state in
            self?.bottom.updatePower(state)
            guard let self, case .power = hub.card else { return }
            // The card gets the details that arrive later, and leaves together with the charger.
            if let state { hub.card = .power(state) } else { hideCard() }
        }.store(in: &observations)
        hub.downloads.finished = { [weak self] file in
            self?.hub.shelf.add(download: file.url)
            self?.show(.download(file))
        }
        hub.agents.announce = { [weak self] in self?.show(.agent($0)) }
        hub.volume.announce = { [weak self] in self?.show(.volume($0)) }
        hub.volume.brightness.changed = { [weak self] source, percent in self?.show(.brightness(source, percent)) }
        hub.volume.transport = { [weak self] in self?.show(.media($0)) }
        hub.agents.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.hub.agentsChanged()
            if self?.hub.liveActivity.visible == true { self?.changeActivity { _ in } }
        }.store(in: &observations)
        hub.sound.$devices.map(\.count).merge(with: hub.player.$playing.map(\.count)).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.hub.devicesChanged() }.store(in: &observations)
        let input = hub.inputSafety
        hub.volume.interrupted = { [weak input] in input?.send(.disabled) }
        input.recheck = { [weak self] in self?.hub.tray.checkAccess() }
        input.onChange = { [weak self] state in
            self?.hub.volume.inputAllowed = state.open
            self?.studioOperation.scrolling?.accessPaused = state.pausesAccessibility
            if state.pausesAccessibility { self?.studioOperation.films?.recorder?.stopShortcutLabels() }
        }
        input.start()
        hub.tray.$allowed.removeDuplicates().sink { [weak input] trusted in
            input?.send(.trusted(trusted))
        }.store(in:&observations)
        bubble.toShelf = { [weak self] urls, done in
            guard let self else { return done([]) }
            self.drop(urls, completion: done)
        }
        bubble.theme = { [weak self] in self?.hub.dock.popupTheme(on: $0.dockKey) ?? .glass }
        bubble.surfaces = { [weak self] screen in
            guard let self else { return (nil, nil) }
            let island = panel.screen == screen && panel.isVisible && !hub.open && hub.card == nil ? panel.frame : nil
            return (island, hub.dock.reservedFrames[screen.dockKey])
        }
        bubble.animated = { [weak self] in self?.reduceMotion == false }
        startSources()
        bubble.restore()
        hub.apps.prepareHome(hub.options.home.apps)
        hub.dock.openPage = { [weak self] page in self?.expand(page) }
        bottom.hold = { [weak self] in self?.dock.holdIndicators($0) }
        bottom.occupied = { [weak self] in self?.dock.indicatorsMoved($0) }
        hub.dock.$options.removeDuplicates { prior,next in
            prior.agentDisplay == next.agentDisplay && prior.popover == next.popover &&
            prior.selected == next.selected && prior.locations == next.locations &&
            prior.profiles.elementsEqual(next.profiles) { $0.id == $1.id && $0.theme == $1.theme }
        }.combineLatest(hub.dock.$previewing.removeDuplicates()).dropFirst().receive(on:DispatchQueue.main)
            .sink { [weak self] _ in
                self?.bottom.refresh()
                if self?.bubble.bubble.shown == true { self?.bubble.refreshTheme() }
            }.store(in:&observations)
        dock.onLayout = { [weak self] in self?.bottom.refresh() }
        dock.start()
    }

    private func startSources() {
        hub.player.configure(hub.options.media)
        hub.airpods.enabled = hub.options.compact.airpods
        hub.power.enabled = hub.options.compact.power
        hub.downloads.enabled = hub.options.compact.downloads
        hub.agents.options = hub.options.agents
        let options = hub.options.agents
        hub.relay.configure(options)
        AgentActivityMonitor.shared.configure(codex: options.codexActivity, claude: options.claudeActivity,
                                              questions: options.questions != .off, preview: options.questions == .preview,
                                              details:options.sessionDetails, origins:options.showsOrigins)
        changeActivity {
            if !options.codexActivity || !options.showCompletion { $0.codex.finished = false }
            if !options.claudeActivity || !options.showCompletion { $0.claude.finished = false }
        }
        hub.volume.enabled = hub.options.compact.volume
        let popups = hub.options.popups
        hub.volume.configureIndicators(display: popups.display, keyboard: popups.keyboard, transport: popups.transport)
        followInputSource(popups.inputSource)
        hub.agentsChanged()
        bubble.options = hub.options.bubble
        if bubble.bubble.shown { bubble.refreshTheme() }
        hub.shots.options = hub.options.shots
        Haptics.enabled = hub.options.behavior.haptics
    }

    private func followInputSource(_ enabled: Bool) {
        guard enabled != (inputListener != nil) else { return }
        let center = DistributedNotificationCenter.default()
        if let inputListener {
            center.removeObserver(inputListener)
            self.inputListener = nil
            lastInput = nil
        } else {
            lastInput = Self.inputSource()?.id
            let name = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
            inputListener = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.hub.options.popups.inputSource, let input = Self.inputSource(), input.id != self.lastInput else { return }
                    self.lastInput = input.id
                    self.show(.input(input.name))
                }
            }
        }
    }

    private static func inputSource() -> (id:String,name:String)? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let name = TISGetInputSourceProperty(source, kTISPropertyLocalizedName) else { return nil }
        let label = Unmanaged<CFString>.fromOpaque(name).takeUnretainedValue() as String
        let identifier = TISGetInputSourceProperty(source,kTISPropertyInputSourceID).map {
            Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String
        }
        return (identifier ?? label,label)
    }

    private func previewQuestion() {
        if hub.open { collapse() }
        demonstration?.cancel()
        demonstration = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            self?.demonstration = nil
            self?.refreshActivity(AgentActivityMonitor.shared.snapshot)
        }
        refreshActivity(AgentActivityMonitor.shared.snapshot)
    }

    private func refreshActivity(_ update: AgentActivityScan.Update) {
        changeActivity {
            $0.codex.update(update.codex)
            $0.claude.update(update.claude)
            $0.codex.questions = update.questions.filter { $0.agent == .codex }
            $0.claude.questions = update.questions.filter { $0.agent == .claude }
            $0.protect(enabled:hub.options.agents.questions != .off,preview:hub.canPreviewQuestions)
            if demonstration != nil && !$0.claude.asking { $0.claude.questions = [.example] }
        }
        if case .sessions(let agent, _) = hub.card {
            if let next = NotchCard.projectPreview(agent, in: update.sessions) {
                if next != hub.card {
                    if !hub.open { makeRoom(hub.size(of: next)) }
                    hub.card = next
                    if hub.open { fit(hub.largeSize) } else { settleCard() }
                }
            } else { hideCard() }
        }
        bottom.updateSessions(update.sessions)
        // Never leave an answered question (or a disabled preview) on the screen.
        guard case .question(let shown) = hub.card, !shown.isEmpty else { return }
        let current = hub.liveActivity.pending(shown,showText:hub.canPreviewQuestions)
        if current.isEmpty { hideCard() }
        else if shown != current { hub.card = .question(current) }
    }

    // Crossing the camera does not send a new mouseEntered event.
    func switchHoveredAgent(_ offset: CGFloat) {
        guard hub.options.behavior.hover, hub.activity.both,
              abs(offset) <= hub.cameraWidth / 2 + hub.activity.side, pointsToAgent(offset),
              let next = hub.activity.provider(left: offset < 0) else { return }
        switch hub.card {
        case .sessions(let current, _) where current != next:
            _ = interactWithAgent(offset, hover: true)
        case .question(let asked) where asked.first?.agent != next:
            _ = interactWithAgent(offset, hover: true)
        default: break
        }
    }

    private func interactWithAgent(_ offset: CGFloat, hover: Bool) -> Bool {
        AgentNavigator.interact(hub.activity, left: offset < 0, hover: hover, options: hub.options.agents) {
            show($0, untilExit: true)
        }
    }

    private func changeActivity(_ edit: (inout AgentActivity) -> Void) {
        var activity = hub.liveActivity
        edit(&activity)
        activity.showLimits(hub.agents.usage)
        guard activity != hub.liveActivity else { return }
        // The window makes room before the badges appear. The volume may have to go below them, or back beside the camera.
        let old = hub.size
        if hub.options.popups.agentEdge == .top {
            makeRoom(hub.size(of: hub.card, collapsed: compactWidth(activity), beside: activity))
        }
        hub.liveActivity = activity
        hub.agents.hasLiveBadge = activity.visible
        bottom.refresh()
        updateSize()
        // A badge shows itself even if the resting notch is hidden.
        updateIdlePanel()
        if !hub.open, hub.card != nil, hub.size != old { settleCard() }
    }

    private func compactWidth(_ activity: AgentActivity) -> CGFloat {
        hub.options.compact.width(camera: hub.cameraWidth, playing: hub.player.showsPlayback,
                                  listening: hub.airpods.pair != nil, downloading: hub.showsDownloads,
                                  agentSide: activity.compactSide(downloading: hub.showsDownloads))
    }
    /// A closed notch or its card is going to be this big. The window never gets smaller here, because the shape is still moving.
    private func makeRoom(_ size: CGSize) {
        guard !hub.open, resize == nil, !reduceMotion else { return }
        let now = CGSize(width: panel.frame.width - 2 * room, height: panel.frame.height - room)
        guard size.width > now.width || size.height > now.height else { return }
        fit(CGSize(width: max(size.width, now.width), height: max(size.height, now.height)), swinging: true)
    }

    private func playAgentAlert() {
        guard !hub.quick.quiet else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now-lastAgentSound >= 1 else { return }
        lastAgentSound = now
        NSSound.beep()
    }

    private func finished(_ agent: Agent) {
        guard hub.options.agents.showCompletion else { return }
        if hub.options.agents.completionSound { playAgentAlert() }
        let duration = hub.options.agents.duration
        let status = agent == .codex ? \AgentActivity.codex : \AgentActivity.claude
        changeActivity { $0[keyPath: status].finished = true }
        completions[agent]?.cancel()
        completions[agent] = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            self?.changeActivity { $0[keyPath: status].finished = false }
            self?.completions[agent] = nil
        }
    }

    @objc func screenChanged() {
        invalidateCoverage()
        // The frozen picture doesn't fit any more, unless the displays only slept.
        let frames = NSScreen.screens.map(\.frame)
        if frames != knownFrames { knownFrames = frames; session?.act(.cancel) }
        pendingShrink?.cancel()
        pendingShrink = nil
        bottom.refresh()
        let current = NSScreen.notchlyDisplay
        if current?.dockKey != notchScreenKey,hub.card?.kind == .question { hideCard() }
        notchScreenKey = current?.dockKey
        guard let screen = current else { return }
        hub.volume.brightness.reconnect()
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
        updateIdlePanel()
    }

    /// Explicit commands and a selected HUD can always open the panel. When
    /// it returns to rest, remove the entire hit-test window as well.
    private func updateIdlePanel() {
        let wanted = hub.open || hub.card != nil || hub.activity.visible || hub.showsDownloads || hub.options.behavior.showsIdleNotch
        if wanted {
            if !panel.isVisible { panel.orderFrontRegardless() }
            panel.joinDesktops()
        } else {
            hover.cancel()
            if panel.isVisible { panel.orderOut(nil) }
        }
    }

    @objc private func rest(_ note:Notification) {
        let initial = pauses.isEmpty
        pauses.insert(note.name)
        guard initial else { return }
        hover.cancel()
        hub.monitor.suspended = true
        hub.power.suspended = true
        hub.inputSafety.send(.asleep(true))
        hub.volume.rests = true
        hub.player.suspended = true
        hub.widgets.day.suspended = true
        dock.resting = true
        bottom.refresh()
        if hub.card?.kind == .question { hideCard() }
    }
    @objc private func wake(_ note:Notification) {
        switch note.name {
        case NSWorkspace.didWakeNotification:pauses.remove(NSWorkspace.willSleepNotification)
        case NSWorkspace.screensDidWakeNotification:pauses.remove(NSWorkspace.screensDidSleepNotification)
        case NSWorkspace.sessionDidBecomeActiveNotification:pauses.remove(NSWorkspace.sessionDidResignActiveNotification)
        default:break
        }
        guard pauses.isEmpty else { return }
        hub.monitor.suspended = false
        // No card appears before this, not even the one for a charger that came in the meantime.
        hub.volume.rests = false
        hub.power.suspended = false
        hub.inputSafety.check()
        hub.inputSafety.send(.asleep(false))
        hub.player.suspended = false
        dock.resting = false
        hub.widgets.day.suspended = false
        hub.widgets.clocks.refresh()
        screenChanged()
        hub.relay.wake()
        AgentActivityMonitor.shared.rescan()
    }
    @objc private func menuBegan() { hover.cancel(); holds += 1 }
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
        if !hub.options.behavior.hover { hover.cancel() }
        if let card = hub.card, card.kind.edge(in: hub.options.popups) != .top { hideCard() }
        startSources()
        bottom.refresh()
        updateSize()
        updateIdlePanel()
        if hub.open || hub.card != nil {
            pendingShrink?.cancel()
            pendingShrink = nil
            fit(hub.size)
        }
    }

    private func updateSize() {
        let newWidth = compactWidth(hub.activity)
        guard newWidth != hub.collapsedWidth else { return }
        if !hub.open, hub.card != nil {
            // A completion can be wider than the indicator below the camera.
            // Make room for it before SwiftUI draws the first frame.
            let old = hub.cardSize.width
            makeRoom(hub.size(of: hub.card, collapsed: newWidth))
            hub.collapsedWidth = newWidth
            if hub.cardSize.width != old { settleCard() }
            return
        }
        let grows = newWidth > hub.collapsedWidth, alone = !hub.open && hub.card == nil && resize == nil
        // The window makes room before the notch gets wider, and follows after it got narrower.
        if alone, grows, !reduceMotion { fit(CGSize(width: newWidth, height: hub.cameraHeight), swinging: true) }
        hub.collapsedWidth = newWidth
        guard alone else { return }
        settling?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !hub.open, hub.card == nil, resize == nil else { return }
            fit(hub.size)
        }
        settling = work
        if reduceMotion { work.perform() } else { DispatchQueue.main.asyncAfter(deadline: .now() + Motion.settled, execute: work) }
    }

    /// The closed notch fills its window exactly, so that nothing around it is covered.
    /// An open one has some room to swing. That room is empty and lets clicks through.
    private func fit(_ size: CGSize, swinging: Bool? = nil, opening: Bool = false) {
        room = swinging ?? (hub.open || hub.card != nil) ? Motion.swing : 0
        // The menu hangs below the open panel.
        let menu = hub.open || opening ? hub.menuSize : .zero, width = max(size.width, menu.width)
        let height = size.height + menu.height + hub.extraHeight + room
        let frame = NSRect(x: (screenTop.x - width / 2).rounded() - room, y: screenTop.y - height,
                           width: width + 2 * room, height: height)
        guard frame != panel.frame else { return }
        panel.setFrame(frame,display:true,animate:false)
        // SwiftUI has to know the new size before an animation starts. Otherwise the black shape
        // begins at the corner of the bigger window instead of growing out of the notch.
        surface.layoutSubtreeIfNeeded()
        surface.updateTrackingAreas()
    }
    /// How much empty room the window has at the sides and below now.
    private(set) var room: CGFloat = 0

    // SwiftUI animates the black silhouette. Keep its transparent AppKit host big
    // enough for both endpoints so the bottom edge is never cut off mid-transition.
    private func prepareTransition(to size: CGSize) {
        pendingShrink?.cancel()
        pendingShrink = nil
        let mouse = mouse
        if containsMouse() { before = areas(hub.size) }
        let left = before.contains { $0.contains(mouse) } && !areas(size).contains { $0.contains(mouse) }
        if !left { before = [] }
        updateTracking()
        let now = CGSize(width: panel.frame.width - 2 * room, height: panel.frame.height - room - hub.menuSize.height - hub.extraHeight)
        let both = CGSize(width: max(now.width, size.width), height: max(now.height, size.height))
        fit(reduceMotion && !left ? size : both)
        catcher.isHidden = !left
        if left { catcher.frame = NSRect(x: mouse.x - panel.frame.minX - 24, y: mouse.y - panel.frame.minY - 24, width: 48, height: 48) }
        guard both != size, !reduceMotion || left else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            pendingShrink = nil
            if hub.open, before.isEmpty { fit(hub.largeSize) }
        }
        pendingShrink = work
        DispatchQueue.main.asyncAfter(deadline: .now() + SectionID.transitionDuration + 0.03, execute: work)
    }

    private var canHover: Bool {
        !hub.open && !ignoreHover && holds == 0 && resize == nil && pauses.isEmpty &&
        hub.card?.kind != .question && hub.options.behavior.hover &&
        (hub.options.behavior.showsIdleNotch || hub.activity.visible || hub.showsDownloads)
    }

    func hoverBegan() {
        questionExit?.cancel()
        guard canHover else { return }
        prefetchCoverage()
        hover.begin(delay: hub.options.behavior.openMS / 1000, eligible: { [weak self] in
            guard let self, canHover, panel.isVisible, containsMouse(), NSEvent.pressedMouseButtons == 0 else { return false }
            // A temporary volume or brightness card can cover a window the pointer wants.
            return hub.card?.isIndicator != true || mouse.y >= screenTop.y - hub.cameraHeight
        }, open: { [weak self] in
            guard let self else { return }
            let offset = mouse.x - screenTop.x
            if pointsToDownload(offset) { expand(.shelf, for: 0.36); return }
            let overAgent = hub.card == nil && pointsToAgent(offset)
            if overAgent, interactWithAgent(offset, hover: true) { return }
            expand(overAgent ? .agents : hub.cardPage, for:0.36)
        })
    }

    func hoverEnded() {
        hover.cancel()
        ignoreHover = false
        guard !hub.open, hub.card?.kind == .question else { return }
        questionExit?.cancel()
        // Tracking areas are recreated when the panel grows. Give the pointer
        // time to cross from the pixel badge to the card without dismissing it.
        let work = DispatchWorkItem { [weak self] in
            guard let self, !hub.open, hub.card?.kind == .question, !containsMouse() else { return }
            hideCard()
        }
        questionExit = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    private func pointsToDownload(_ offset: CGFloat) -> Bool {
        hub.card == nil && hub.showsDownloads &&
        hub.activity.downloadHit(offset, camera: hub.cameraWidth, playing: hub.showsMusic)
    }

    private func pointsToAgent(_ offset: CGFloat) -> Bool {
        guard hub.activity.visible else { return false }
        if hub.activity.hit(offset, camera: hub.cameraWidth) { return true }
        // The free side shows the remaining limit when no media or file needs it.
        guard !hub.showsMusic, !hub.showsDownloads else { return false }
        let side = hub.cameraWidth / 2
        if offset < -side { return hub.activity.claude.visible && hub.airpods.pair == nil }
        return offset > side && hub.activity.codex.visible && hub.airpods.pair?.charge?.lowest == nil && hub.shelf.count == 0
    }

    func compactClick(_ offset: CGFloat) {
        // Whoever clicks here wants to use Notchly, with the keys too.
        hover.confirm()
        defer { if hub.open { panel.makeKey() } }
        let side = hub.cameraWidth / 2
        if pointsToDownload(offset) { expand(.shelf); return }
        if hub.card == nil || hub.card?.kind == .question, pointsToAgent(offset),
           interactWithAgent(offset, hover: false) { return }
        if hub.options.tabs.hidden.contains(.agents),
           (hub.card == nil && pointsToAgent(offset)) || hub.cardPage == .agents { hub.showActivity() }
        else if hub.card != nil { expand(hub.cardPage) }
        else if pointsToAgent(offset) { expand(.agents) }
        else if abs(offset) > side && hub.showsMusic { expand(.music) }
        // The charge takes the place of the number of files.
        else if offset > side && hub.shelf.count > 0 && hub.airpods.pair?.charge == nil { expand(.shelf) }
        else { expand(nil) }
    }

    private func showAirPods() {
        guard let pair = hub.airpods.pair, pair.charge != nil else { return }
        show(.airpods(pair))
    }

    func quickModeChanged() {
        if hub.quick.quiet {
            if let card = hub.card, !hub.quick.allows(card) { hideCard() }
            if let card = bottom.card, !hub.quick.allows(card) { bottom.dismiss(immediate:true) }
        }
        hub.questionPolicyChanged?()
    }

    /// A card extends the surface below the camera or below an open tab bar.
    /// Repeated key presses update the same view and restart only its dismissal.
    private func show(_ card: NotchCard, untilExit: Bool = false) {
        guard !hub.volume.rests, hub.quick.allows(card) else { return }
        var card = card
        if case .sessions(let agent, _) = card {
            guard !freezing, session == nil, hub.options.agents.showsOrigins, AgentActivityMonitor.shared.snapshot.sessions.contains(where: { $0.isProject(for: agent) }) else { return }
        }
        if case .question(let asked) = card {
            guard !freezing,session == nil else { return }
            // The example of the settings belongs to no session, so its badge has to be there first.
            if asked.first?.isExample == true, demonstration == nil { previewQuestion() }
            let pending = hub.liveActivity.pending(asked,showText:hub.canPreviewQuestions)
            guard !pending.isEmpty else { return }
            card = .question(pending)
        }
        if card.kind.edge(in: hub.options.popups) == .bottom {
            bottom.show(card, untilExit: untilExit)
            return
        }
        questionExit?.cancel()
        cardTask?.cancel()
        if !untilExit {
            let work = DispatchWorkItem { [weak self] in self?.hideCard() }
            cardTask = work
            DispatchQueue.main.asyncAfter(deadline: .now() + card.seconds * hub.options.popups.duration.multiplier, execute: work)
        }
        if card.kind == hub.card?.kind, card.size(hub.options.popups) == hub.card?.size(hub.options.popups) {
            hub.card = card
            return
        }
        if hub.open {
            hub.card = card
            fit(hub.largeSize)
            return
        }
        resize?.cancel()
        resize = nil
        updateSize()
        let hovered = containsMouse(), old = hub.size, new = hub.size(of: card)
        if card.usesPanelSurface(hub.options.popups) { lookBehind(new) }
        fit(CGSize(width: max(old.width, new.width), height: max(old.height, new.height)), swinging: true)
        hub.card = card
        settleCard()
        // The card may open under a mouse that is busy with the window below.
        if !hovered { ignoreHover = containsMouse() }
        panel.orderFrontRegardless()
    }

    private func settleCard() {
        settling?.cancel()
        let settled = DispatchWorkItem { [weak self] in
            guard let self, !hub.open, hub.card != nil else { return }
            fit(hub.size)
        }
        settling = settled
        if reduceMotion { settled.perform() }
        else { DispatchQueue.main.asyncAfter(deadline: .now() + Motion.settled, execute: settled) }
    }

    private func hideCard() {
        cardTask?.cancel()
        guard hub.card != nil else { return }
        hub.card = nil
        guard hub.open else { shrink(); return }
        guard !reduceMotion else { fit(hub.largeSize); return }
        // Leave the transparent host in place until the card has faded.
        let work = DispatchWorkItem { [weak self] in
            guard let self, hub.open, hub.card == nil, pendingShrink == nil, before.isEmpty else { return }
            fit(hub.largeSize)
        }
        cardTask = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.settled, execute: work)
    }

    func didInteract() { grace = now + 0.4; outsideSince = nil }
    /// Whoever types doesn't have the mouse over the panel. It stays open a while longer.
    func didType() { grace = now + 8; outsideSince = nil }

    /// ⌘1 to ⌘9 open pages, ⌘← and ⌘→ change the song.
    func commanded(_ event: NSEvent, _ key: String) -> Bool {
        guard hub.open else { return false }
        let pages = NavPill.pages(hub)
        if key == "," {
            hub.openSettings()
        } else if key == "f", hub.page == .shelf {
            if !hub.smartShelf { hub.toggleSmartShelf() }
            hub.shelf.searchRequested = true
        } else if let number = Int(key), pages.indices.contains(number - 1) {
            hub.go(pages[number - 1])
        } else if event.keyCode == 123 || event.keyCode == 124 {
            // In a text field they go to its ends.
            if let text = panel.firstResponder as? NSTextView, !text.string.isEmpty { return false }
            if !event.isARepeat { event.keyCode == 123 ? hub.player.previous() : hub.player.next() }
        } else { return false }
        didType()
        return true
    }

    /// Whether the key belongs to the panel and not to a text field in it.
    func typed(_ event: NSEvent) -> Bool {
        guard hub.open else { return false }
        didType()
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key: KeyPilot.Key? = switch (event.keyCode, modifiers) {
        case (123, []): .way(.left)
        case (124, []): .way(.right)
        case (125, []): .way(.down)
        case (126, []): .way(.up)
        case (36, []), (76, []): .enter
        case (49, []): .space
        case (51, []), (117, []): .delete
        case (48, []): .page(1)
        case (48, .shift): .page(-1)
        default: nil
        }
        guard let key else { return false }
        return hub.keys.press(key, text: (panel.firstResponder as? NSTextView)?.string, held: event.isARepeat)
    }

    /// Two fingers to the side turn the page. True if the lists don't get the event, at least not yet.
    func scrolled(_ event: NSEvent) -> Bool {
        // The wheel of a mouse has no phases.
        guard hub.open, !event.phase.isEmpty || !event.momentumPhase.isEmpty else { return false }
        if event.phase == .mayBegin {
            waiting = [event]
            return true
        }
        let step: SwipeReader.Step = !event.momentumPhase.isEmpty ? .coasts : event.phase == .began ? .began : event.phase.contains(.ended) || event.phase.contains(.cancelled) ? .ended : .moved
        let answer = swipe.read(step, event.scrollingDeltaX, event.scrollingDeltaY, at: event.timestamp,
                                scrolls: { canScroll($0, at: event.locationInWindow) }, leads: { hub.neighbor($0) != nil })
        let held = waiting
        waiting = answer == .wait ? held + [event] : []
        switch answer {
        case .wait, .nothing: break
        case .scroll:
            held.forEach(panel.scroll)
            return false
        case .follow(let way):
            if !reduceMotion { hub.swipe.follow(way, page: hub.page.rawValue, free: hub.neighbor(way < 0 ? 1 : -1) != nil) }
        case .turn(let step):
            didInteract()
            if let next = hub.neighbor(step) {
                let page = hub.page.rawValue
                hub.go(next, swiped: true)
                if !reduceMotion { withAnimation(.easeOut(duration: 0.17)) { hub.swipe.leave(step, page: page) } }
            }
        case .back: withAnimation(Motion.page) { hub.swipe.release() }
        }
        return true
    }

    /// Whether something under the mouse can still scroll to this side, like the cards of the clipboard.
    private func canScroll(_ way: CGFloat, at point: NSPoint) -> Bool {
        func look(_ view: NSView) -> Bool {
            if let list = view as? NSScrollView, let content = list.documentView, list.convert(list.bounds, to: nil).contains(point) {
                let seen = list.contentView.bounds, end = content.frame.maxX - seen.width
                if way < 0 ? seen.minX < end - 1 : seen.minX > content.frame.minX + 1 { return true }
            }
            return view.subviews.contains(where: look)
        }
        return look(surface)
    }

    // MARK: Pictures of the screen

    /// Freezes all displays, so that people can choose a part of them without a hurry.
    func capture(_ start:CaptureKind,leaving:Bool = false) {
        performStudio(start == .screen ? .display:start == .words ? .recognition:.region,leaving:leaving)
    }
    func freezeStudio(_ start:CaptureKind,command:StudioCommand,leaving:Bool,target:String?) {
        session?.hurry()
        guard session == nil, !freezing else { return }
        guard hub.shots.source.allowed() else { return askForScreen() }
        freezing = true
        // The card needs a moment to go, and until then the panel around it stays out of the picture as well.
        let asked = hub.card?.kind == .question
        if asked { hideCard() }
        bottom.capturing = true
        dock.capturing = true
        Task {
            defer {
                freezing = false
                if session == nil { bottom.capturing = false; dock.capturing = false }
            }
            if leaving, hub.open {
                // The panel only brought people here.
                collapse()
                try? await Task.sleep(for: .seconds(reduceMotion ? 0.05 : Motion.settled))
            }
            // What was only opened to start this isn't meant, the Dock below it is.
            if leaving { dock.popup.hide(immediate:true) }
            // Keep the closed notch and question text out of our own captures.
            let includePanel = !leaving && !asked && (hub.open || hub.card != nil)
            let hidden = includePanel ? [] : [CGWindowID(max(0, panel.windowNumber))]
            let source = hub.shots.source
            let shots = hub.studio.options
            var exclusions = Set(hidden).union(hub.pins.windowNumbers).union(studioOperation.ignore())
            if leaving { exclusions.insert(CGWindowID(max(0,dock.popup.panel.windowNumber))) }
            if shots.flag("noDock") { exclusions.formUnion(dock.windowNumbers) }
            let screens:[FrozenScreen]?
            if let configured = source.configured,shots.flag("cursor") || shots.flag("noDesktop") {
                screens = try? await configured(exclusions,shots.flag("cursor"),!shots.flag("noDesktop"))
            } else {
                screens = try? await source.freeze(exclusions)
            }
            guard let screens,!screens.isEmpty else {
                if !source.allowed() { askForScreen() }
                else { hub.studio.note(tr("Не вдалося зняти екран. Спробуй ще раз.","Capture failed. Try again.","Не удалось снять экран. Попробуй ещё раз.")) }
                return
            }
            let session = begin()
            prepare(session,for:command,target:target)
            session.begin(screens, start: start, mouse: mouse, level: captureLevel)
        }
    }
    /// Checks put it under the wallpaper.
    var captureLevel = NSWindow.Level.screenSaver

    private func edit(_ shot: Shot) {
        if hub.studio.options.captureEditor { collapse();hub.studio.open(shot.url);return }
        guard session == nil, !freezing, let image = Shots.picture(shot.url),
              let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return hub.shots.look() }
        collapse()
        let camera = screen.safeAreaInsets.top > 0 ? CGSize(width: hub.cameraWidth, height: hub.cameraHeight) : .zero
        begin().edit(image, on: screen, camera: camera, level: captureLevel)
    }

    private func begin() -> CaptureSession {
        bottom.capturing = true
        dock.capturing = true
        let session = CaptureSession(options: hub.options.shots, source: hub.shots.source, still: reduceMotion)
        self.session = session
        // The panel neither opens nor closes below the frozen screen.
        menuBegan()
        session.deliver = { [weak self] in self?.hub.shots.take($0) }
        session.read = { [weak self] in self?.hub.shots.read($0) }
        session.color = { [weak self] in self?.hub.shots.picked($0) }
        session.ended = { [weak self, weak session] in
            guard let self, let model = session?.model else { return }
            var options = hub.options.shots
            (options.ink, options.markerInk, options.size) = (model.ink, model.markerInk, model.size)
            if options != hub.options.shots { hub.options.shots = options }
            self.session = nil
            bottom.capturing = false
            dock.capturing = false
            menuEnded()
        }
        return session
    }

    private func askForScreen() {
        let asked = "panel.shots.asked"
        // The first time macOS asks by itself and puts Notchly on its list. Later it stays silent, so somebody has to show the way.
        guard UserDefaults.standard.bool(forKey: asked) else {
            UserDefaults.standard.set(true, forKey: asked)
            if hub.shots.source.ask() { return hub.shots.look() }
            return show(.shot(ShotNews(kind: .failed, title: tr("Дозволь запис екрана", "Allow Screen Recording"), detail: tr("Увімкни Notchly у вікні macOS", "Turn on Notchly in the window of macOS"))))
        }
        collapse()
        guide.show(hub.tray.accessApp, for: .screen) { [weak self] in self?.hub.shots.look() }
    }

    func dragBegan() {
        hub.dropping = true
        Haptics.tap()
        if !hub.open { expand(nil) }
    }
    func dragEnded() { hub.dropping = false }
    func drop(_ urls: [URL], completion: @escaping @MainActor (Set<URL>) -> Void) {
        let temporary = urls.filter { bubble.bubble.isOwn($0) }
        hub.shelf.adopt(urls, copying: temporary) { [weak self] accepted in
            if !accepted.isEmpty { self?.expand(.shelf, for: 1.4) }
            completion(accepted)
        }
    }
    /// Without a page it opens the last one. A second click on the same place closes the panel.
    func toggle(_ page: SectionID? = nil) {
        // A page without a tab can't open, so it is like no page.
        let page = page.flatMap { hub.options.tabs.hidden.contains($0) ? nil : $0 }
        if hub.open && (page == nil || page == hub.page) { collapse() } else { expand(page, for: 6) }
    }
    /// The shortcut brings the keyboard along: the arrows work at once.
    func toggleWithKeys() {
        toggle()
        guard hub.open else { return }
        panel.makeKey()
        hub.keys.wake()
        didType()
    }

    func expand(_ target: SectionID?, for seconds: TimeInterval = 0.8) {
        hover.cancel()
        if !hub.open { cardTask?.cancel() }
        resize?.cancel()
        resize = nil
        ignoreHover = false
        grace = now + seconds
        outsideSince = nil
        lastMouseInside = containsMouse()
        if let target, !hub.options.tabs.hidden.contains(target) { hub.go(target) }
        else if !hub.open { hub.go(hub.options.tabs.start(hub.options.behavior.startPage ?? hub.page)) }
        if !hub.open {
            lookBehind(hub.largeSize)
            // SwiftUI has to know the new window before anything changes in it, otherwise the shape jumps to the side.
            fit(hub.largeSize, swinging: true, opening: true)
            hub.card = nil
            hub.open = true
            hub.apps.prepareHome(hub.options.home.apps)
            updateTracking()
        }
        panel.orderFrontRegardless()
    }

    private func updateTracking() {
        guard hub.open, !hub.pinned || !before.isEmpty else {
            tracking?.invalidate()
            tracking = nil
            outsideSince = nil
            return
        }
        guard tracking == nil else { return }
        let timer = Timer(timeInterval:0.1,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated { self?.monitor() }
        }
        timer.tolerance = 0.025
        tracking = timer
        RunLoop.main.add(timer, forMode:.common)
    }

    @objc private func invalidateCoverage() {
        prefetch?.cancel()
        prefetch = nil
        coverage = nil
    }

    private func prefetchCoverage() {
        guard hub.options.appearance.isGlass, prefetch == nil else { return }
        let window = panel.windowNumber
        if let coverage, coverage.window == window, now - coverage.time < 0.1 { return }
        prefetch = Task { [weak self] in
            let frames = await Task.detached(priority:.userInitiated) { WindowsBehind.frames(below:window) }.value
            guard !Task.isCancelled, let self else { return }
            prefetch = nil
            coverage = (window, now, frames)
        }
    }

    /// The upper part of the panel is black anyway.
    private func lookBehind(_ size: CGSize) {
        guard hub.options.appearance.isGlass, let top = NSScreen.screens.first?.frame.maxY else { return }
        let area = CGRect(x: screenTop.x - size.width / 2, y: top - screenTop.y + size.height * 0.45, width: size.width, height: size.height * 0.55)
        let window = panel.windowNumber
        let frames: [CGRect]
        if let coverage, coverage.window == window, now - coverage.time < 0.35 {
            frames = coverage.frames
        } else {
            // An instant shortcut has no dwell time. Keep the correct shade
            // on the first frame rather than retinting a visible panel.
            invalidateCoverage()
            frames = WindowsBehind.frames(below:window)
            coverage = (window, now, frames)
        }
        let over = WindowsBehind.cover(area, frames:frames)
        if over != hub.overWindow { hub.overWindow = over }
    }

    /// Only the visible shape counts, not the empty room around it.
    private func containsMouse() -> Bool { areas(hub.size).contains { $0.contains(mouse) } }
    private var mouse: NSPoint { NSEvent.mouseLocation }

    /// The panel, and its menu together with the gap between them.
    private func areas(_ size: CGSize) -> [NSRect] {
        let panel = NSRect(x: screenTop.x - size.width / 2, y: screenTop.y - size.height, width: size.width, height: size.height).insetBy(dx: -1, dy: -1), menu = hub.menuSize
        guard hub.open else { return [panel] }
        var areas = [panel, NSRect(x: screenTop.x - menu.width / 2, y: screenTop.y - size.height - menu.height - 1, width: menu.width, height: menu.height + 1)]
        if let card = hub.card {
            let width = card.size(hub.options.popups).width * hub.options.appearance.scale
            areas.append(NSRect(x: screenTop.x - width / 2, y: screenTop.y - size.height - menu.height - hub.extraHeight,
                                width: width, height: hub.extraHeight))
        }
        return areas
    }

    /// The mouse has moved on, so the place where the panel was is free again.
    private func leaveBehind() {
        before = []
        updateTracking()
        catcher.isHidden = true
        if hub.open, pendingShrink == nil { fit(hub.largeSize) }
    }

    private func monitor() {
        if !before.isEmpty {
            // Whoever moves the mouse may want something from the window behind.
            if !catcher.isHidden, !catcher.frame.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY).contains(mouse) { catcher.isHidden = true }
            if containsMouse() || !before.contains(where: { $0.contains(mouse) }) { leaveBehind() } else { outsideSince = nil; return }
        }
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
        if bottom.card?.kind == .question { bottom.dismiss() }
        if !hub.open, hub.card?.kind == .question { hideCard(); return }
        guard hub.open else { return }
        cardTask?.cancel()
        hub.card = nil
        pendingShrink?.cancel()
        pendingShrink = nil
        tracking?.invalidate()
        tracking = nil
        before = []
        catcher.isHidden = true
        waiting = []
        hub.swipe.release()
        editing = false
        panel.makeFirstResponder(nil)
        if panel.isKeyWindow {
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
        hub.apps.choosing = false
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
            updateIdlePanel()
            // A return during the closing animation can land inside the old
            // tracking area without a second mouseEntered when it shrinks.
            if !containsMouse() { ignoreHover = false }
            else if !ignoreHover && panel.isVisible { hoverBegan() }
        }
        resize = work
        DispatchQueue.main.asyncAfter(deadline:.now() + (reduceMotion ? 0 : Motion.settled), execute:work)
    }
}
