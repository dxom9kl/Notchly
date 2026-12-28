import AppKit
import SwiftUI
import Combine

struct DockLayout {
    let screen: String
    let area: CGRect
    let geometry: DockGeometry
    let profile: DockProfile
    let slots: [DockSlot]
    let overflow: [DockSlot]
    var wallpaper:DockBackdrop?
    /// Empty space at both ends, so that the window doesn't change while an icon is on its way out of the row.
    var room: CGFloat = 0
    // The artwork uses spare screen space only. Hit testing stays on the original row.
    var ghoulRoom: CGFloat? {
        guard profile.theme == .ghoul else { return nil }
        let g = geometry
        let free = g.edge.vertical ? area.height-g.span : area.width-g.span
        return max(0,min(g.cross * (g.edge.vertical ? 0.8:1.25), free/2-g.overhang))
    }
    var frame: CGRect {
        let g = geometry
        let extra = g.overhang+room+(ghoulRoom ?? 0)
        let cross = max((g.amplification*g.unit*1.16).rounded(.up)+(g.edge.vertical ? 174:45), profile.theme == .ghoul ? g.cross+8:0)
        let x = g.edge == .bottom ? extra : g.edge == .right ? cross:6
        let y = g.edge.vertical ? extra:6
        let w = g.edge.vertical ? cross+6:extra*2
        let h = g.edge.vertical ? extra*2:cross+6
        return CGRect(x:g.box.minX-x,y:g.box.minY-y,width:g.box.width+w,height:g.box.height+h)
    }
    var origin: CGPoint { .init(x:geometry.box.minX-frame.minX,y:frame.maxY-geometry.box.maxY) }

    init(screen: String, area: CGRect, edge: DockEdge, profile: DockProfile, slots: [DockSlot], options: DockOptions) {
        self.screen = screen
        self.area = area
        self.profile = profile
        let g = DockGeometry(area:area,edge:edge,size:options.size,length:options.length,zoom:options.magnification,hover:options.hover,spans:slots.map(\.width))
        geometry = g
        overflow = Array(slots.dropFirst(g.count))
        self.slots = Array(slots.prefix(g.count)) + (slots.isEmpty || g.missing > 0 ? [.overflow] : [])
    }
    func atEdge(_ point: CGPoint) -> Bool {
        let box = geometry.box
        switch geometry.edge {
        case .bottom: return point.x >= box.minX-18 && point.x <= box.maxX+18 && abs(point.y-area.minY) <= 6
        case .left: return point.y >= box.minY-18 && point.y <= box.maxY+18 && abs(point.x-area.minX) <= 6
        case .right: return point.y >= box.minY-18 && point.y <= box.maxY+18 && abs(point.x-area.maxX) <= 6
        }
    }
    /// Like in macOS, the strip between the Dock and the edge of the display belongs to its icons. Whoever throws the pointer there has aimed at one.
    func contains(_ point: CGPoint) -> Bool {
        let box = geometry.box
        guard area.contains(point) else { return geometry.contains(point) }
        switch geometry.edge {
        case .bottom: return geometry.contains(CGPoint(x:point.x,y:max(point.y,box.minY)))
        case .left: return geometry.contains(CGPoint(x:max(point.x,box.minX),y:point.y))
        case .right: return geometry.contains(CGPoint(x:min(point.x,box.maxX.nextDown),y:point.y))
        }
    }
    func axis(_ point: CGPoint) -> CGFloat { geometry.edge.vertical ? geometry.box.maxY-point.y:point.x-geometry.box.minX }
    /// The way back: where something in the row is on the display, `lift` points away from its place toward the middle of the screen.
    func point(_ along: CGFloat,lift: CGFloat) -> CGPoint {
        let box = geometry.box
        switch geometry.edge {
        case .bottom: return CGPoint(x:box.minX+along,y:box.midY+lift)
        case .left: return CGPoint(x:box.midX+lift,y:box.maxY-along)
        case .right: return CGPoint(x:box.midX-lift,y:box.maxY-along)
        }
    }
}

@MainActor
final class DockBarState: ObservableObject {
    let panel = DockPanel()
    @Published var layout: DockLayout { didSet { if shown { glide() } else { deferredGlide = true } } }
    private var deferredGlide = false
    @Published var pointer: CGFloat? {
        didSet {
            guard pointer != oldValue else { return }
            moved = ProcessInfo.processInfo.systemUptime
            glide()
        }
    }
    @Published var keyboardApp:pid_t? { didSet { if keyboardApp != oldValue { glide() } } }
    /// Icons are on their way to another size. Only then the row is drawn all the time.
    @Published var gliding = false
    private var moved: TimeInterval = 0
    private var woken: TimeInterval = 0
    private func glide() {
        woken = Date.timeIntervalSinceReferenceDate
        swell.wake(at:woken)
        if !gliding { gliding = true }
    }
    /// The time of a picture. The first one after a pause may still have the date from before it.
    func time(_ picture:Date) -> TimeInterval { max(woken,picture.timeIntervalSinceReferenceDate) }
    /// An icon on its way to another place. Its own place in the row stays empty meanwhile.
    @Published var carry: DockCarry? { didSet { if carry != oldValue { glide() } } }
    /// How long the row was when the icon was lifted. The window keeps that size.
    private(set) var carriedSpan: CGFloat = 0
    func beginCarry(_ new:DockCarry,span:CGFloat) {
        hover?.cancel(); hoverIndex = nil
        owner?.popup.hide(immediate:true)
        carriedSpan = span
        carry = new
        beginDrag()
        pointer = nil
    }
    func endCarry() {
        carry = nil
        carriedSpan = 0
        endDrag()
        owner?.track()
    }
    /// Once in every frame while something moves. The mouse reports itself unevenly, and the row would follow in little jumps.
    func frame() {
        if pointer != nil { owner?.track() }
        if swell.resting,shuffle.resting,ProcessInfo.processInfo.systemUptime-moved > 0.25 { gliding = false }
    }
    /// Counts closed menus, so that the next one is up to date.
    @Published private var menus = 0
    let swell = DockSwell()
    let shuffle = DockShuffle()
    var keyboardPoint: CGFloat? {
        guard let keyboardApp,let i = layout.slots.firstIndex(where:{ $0.app?.processIdentifier == keyboardApp }) else { return nil }
        return layout.geometry.center(i)
    }
    @Published var shown = false
    @Published var reaction: TimeInterval = 0
    @Published var impact: CGFloat = 0.5
    @Published var mascot:DockPet = .off
    var friendBox = CGRect.null
    weak var friendTrack:HamsterTrack?
    var friendFrame:HamsterSprite.Sample?
    var friendMirrored = false
    func touchesFriend(_ point:CGPoint) -> Bool {
        guard mascot != .off,owner?.store.options.flag("pet.click",true) == true else { return false }
        if mascot == .hamster {
            var region = friendBox
            if let friendTrack { region.origin.x += friendTrack.displayedCenter-friendTrack.center }
            return friendFrame?.contains(point,in:region,mirrored:friendMirrored) == true
        }
        guard friendBox.contains(point) else { return false }
        return CGPath(roundedRect:friendBox,cornerWidth:friendBox.width*0.22,cornerHeight:friendBox.height*0.22,transform:nil).contains(point)
    }
    @Published var obstacles:[CGRect] = []
    @Published var friendHover = false
    @Published var cityLights = true
    @Published var snowCleared: TimeInterval = 0
    var hoverIndex: Int?
    var fullScreen = false
    private var presence = DockPresence()
    private var dragEnd:Task<Void,Never>?
    private var insideBar = false
    var interacting:Bool { presence.busy || keyboardApp != nil }
    private var mayConceal:Bool {
        guard let owner,shown else { return false }
        return presence.canConceal(automatic:owner.store.options.autoHide || fullScreen,inside:insideBar,
                                   edge:isAtEdge,popup:owner.popup.display == layout.screen || owner.holdingIndicator(on:layout.screen) || owner.store.message != nil,keyboard:keyboardApp != nil)
    }
    weak var owner: DockController?
    private var conceal: Task<Void,Never>?
    private var hiding: Task<Void,Never>?
    private var reveal: Task<Void,Never>?
    private var hover: Task<Void,Never>?
    private var reacted: Task<Void,Never>?
    private var isAtEdge = false

    init(_ layout: DockLayout, owner: DockController) {
        self.owner = owner
        self.layout = layout
    }
    func show() {
        conceal?.cancel(); conceal = nil
        hiding?.cancel(); hiding = nil
        guard let owner else { return }
        if deferredGlide { deferredGlide = false; glide() }
        if !panel.isVisible {
            panel.ignoresMouseEvents = true
            panel.present(DockBarView(state:self,store:owner.store,hub:owner.hub),at:layout.frame)
        } else if panel.frame != layout.frame { panel.setFrame(layout.frame,display:true) }
        if !shown { shown = true; owner.reserve() }
    }
    private func clearPanel() {
        panel.clear()
        if gliding {
            // The closing transition can end before the last icon settles.
            // Finish it when this bar is shown again, not while offscreen.
            deferredGlide = true
            gliding = false
        }
    }
    func hide(immediate: Bool) {
        conceal?.cancel(); conceal = nil
        reveal?.cancel(); reveal = nil
        hover?.cancel()
        dragEnd?.cancel(); dragEnd = nil
        presence = DockPresence()
        owner?.carrier.forget(self)
        insideBar = false
        pointer = nil; hoverIndex = nil
        shown = false
        panel.ignoresMouseEvents = true
        owner?.reserve()
        hiding?.cancel()
        if immediate {
            isAtEdge = false; clearPanel()
        } else {
            hiding = Task { [weak self] in
                do { try await Task.sleep(for:.milliseconds(235)) } catch { return }
                self?.clearPanel()
            }
        }
    }
    func react(at fraction: CGFloat) {
        // Tile clicks launch their app. Scene interactions belong only to
        // free space, including the gutters between widgets.
        switch layout.profile.theme {
        case .rain: cityLights.toggle()
        case .winter: snowCleared = Date.timeIntervalSinceReferenceDate
        case .reef:
            guard !layout.geometry.edge.vertical,owner?.store.options.flag("decor.fish",true) == true else { return }
        default:return
        }
        impact = min(1,max(0,fraction))
        reaction = Date.timeIntervalSinceReferenceDate
        reacted?.cancel()
        reacted = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(3.2)) } catch { return }
            self?.reaction = 0
        }
    }
    /// Nothing may appear or go below a frozen screen, as it would jump when the screen moves on.
    func rest() {
        conceal?.cancel(); conceal = nil
        reveal?.cancel(); reveal = nil
        hover?.cancel()
        hoverIndex = nil
    }
    func menu(_ id:ObjectIdentifier,began:Bool,at point:CGPoint) {
        let associated = layout.geometry.box.insetBy(dx:-4,dy:-4).contains(point) || insideBar ||
            (owner?.popup.display == layout.screen && owner?.popup.box.contains(point) == true)
        presence.tracking(id,began:began,originatesHere:associated)
        if presence.busy { hover?.cancel() }
        if !began { menus &+= 1 }
    }
    /// Whoever clicks has decided, and no list of windows has to open over the app any more.
    func clicked() { hover?.cancel() }
    func beginDrag() {
        guard !presence.dragging else { return }
        presence.drag(true)
        hover?.cancel()
        conceal?.cancel(); conceal = nil
        // AppKit consumes mouseUp in some dragging sessions and on Esc.
        // Check only while a button is actually held.
        dragEnd = Task { [weak self] in
            while NSEvent.pressedMouseButtons & 1 != 0 {
                do { try await Task.sleep(for:.milliseconds(140)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            self?.endDrag()
            self?.owner?.track()
        }
    }
    func endDrag() {
        guard presence.dragging else { return }
        dragEnd?.cancel(); dragEnd = nil
        presence.drag(false)
    }
    func track(_ point: CGPoint) {
        guard let owner else { return }
        if carry != nil {
            // The mouse has an icon in its hand, so the row lies still below it and stays where it is.
            if pointer != nil { pointer = nil }
            if panel.ignoresMouseEvents { panel.ignoresMouseEvents = false }
            insideBar = true
            conceal?.cancel(); conceal = nil
            return
        }
        let options = owner.store.options
        let edge = layout.atEdge(point)
        if !shown && (options.autoHide || fullScreen) {
            if edge && !isAtEdge {
                // Videos have their time line at the lower edge. There the Dock waits for somebody who really wants it.
                if options.immediate && !fullScreen { show() }
                else {
                    let wait = fullScreen ? 450:150
                    reveal = Task { [weak self] in
                        do { try await Task.sleep(for:.milliseconds(wait)) } catch { return }
                        guard let self, isAtEdge else { return }
                        show()
                        track(NSEvent.mouseLocation)
                    }
                }
            }
            if !edge { reveal?.cancel(); reveal = nil }
        }
        isAtEdge = edge
        guard shown else { return }
        let g = layout.geometry
        let overPet = touchesFriend(point)
        if overPet != friendHover { friendHover = overPet }
        let near = layout.contains(point)
        var inside = near || overPet
        if !inside && pointer != nil && !friendBox.contains(point) {
            // Holding the pointer over a raised icon keeps the row open. As in macOS, it goes five points above it.
            let reach = max(5,5+g.amplification*g.unit-g.pad)
            let expanded = g.box.insetBy(dx:g.edge.vertical ? -reach:-5,dy:g.edge.vertical ? -5:-reach)
            inside = expanded.contains(point) && layout.frame.contains(point)
        }
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        insideBar = inside
        if mayConceal {
            if conceal == nil {
                conceal = Task { [weak self] in
                    do { try await Task.sleep(for:.milliseconds(485)) } catch { return }
                    guard let self else { return }
                    conceal = nil
                    if mayConceal { hide(immediate:false) }
                }
            }
        } else { conceal?.cancel(); conceal = nil }
        let next = inside && !overPet ? layout.axis(point):nil
        guard pointer != next else { return }
        pointer = next
        let index = next.flatMap(g.hit)
        if index != hoverIndex {
            hover?.cancel()
            hoverIndex = index
            if let index,layout.slots.indices.contains(index),layout.slots[index].role == .trash { owner.store.trash.check() }
            guard !interacting,let index,layout.slots.indices.contains(index) else { return }
            let id = layout.slots[index].id,app = options.flag("windows.hover",true) ? layout.slots[index].app:nil
            // The windows of one app must not stay above the icon of another.
            let strange = owner.popup.hover && owner.popup.display == layout.screen && owner.popup.key != id
            guard app != nil || strange else { return }
            let delay = strange ? min(0.16,options.hoverDelay):options.hoverDelay
            hover = Task { [weak self] in
                do { try await Task.sleep(for:.seconds(delay)) } catch { return }
                // WindowServer can take several frames to enumerate windows.
                // Keep magnification responsive and discard a stale hover.
                let rows: [DesktopWindow]
                if let app {
                    let read = Task.detached(priority:.userInitiated) { WindowSystem.read([app]) }
                    rows = await withTaskCancellationHandler { await read.value } onCancel:{ read.cancel() }
                } else { rows = [] }
                guard !Task.isCancelled,let self,let owner = self.owner,shown,hoverIndex == index,
                      !interacting, !owner.popup.showing || owner.popup.hover,
                      layout.slots.indices.contains(index),layout.slots[index].id == id else { return }
                if let app,!app.isTerminated,layout.slots[index].app == app,owner.store.options.flag("windows.hover",true) {
                    owner.switcher.preview(app,at:index,bar:self,automatic:true,snapshot:rows)
                }
                if owner.popup.hover,owner.popup.display == layout.screen,owner.popup.key != id { owner.popup.hide() }
            }
        }
    }
}

@MainActor
final class DockController {
    let hub: Hub
    var store: DockStore { hub.dock }
    let popup = DockPopupHost()
    private let systemDock = SystemDock()
    private let nativeDock = NativeDockMonitor()
    private let clearance = DockClearance()
    lazy var switcher = WindowSwitcher(store)
    private(set) lazy var carrier = DockCarrier(self)
    /// Nothing moves by itself.
    var still:Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || !hub.options.behavior.animations }
    private(set) var bars = [String:DockBarState]()
    private var updates = Set<AnyCancellable>()
    private var monitors = [Any]()
    private var pendingLayout: Task<Void,Never>?
    private var leave: Task<Void,Never>?
    private var displayProbe = DockDisplayProbe()
    private var screenCheck:Task<Void,Never>?
    private var covered = Set<String>()
    /// Displays where an app has the whole Space, seen at the last look.
    private var alone = Set<String>()
    private var checksFullScreen = false
    private var serving = false
    var resting = false { didSet { if oldValue != resting { update() } } }
    /// While somebody takes a picture of the screen, the bars stay like everything else on it. They only stop to follow the mouse.
    var capturing = false {
        didSet {
            guard oldValue != capturing else { return }
            leave?.cancel(); leave = nil
            for bar in bars.values { bar.rest() }
            track()
        }
    }
    /// The bars, but not what opens from them: notes, copies and questions are nobody else's business.
    var windowNumbers:Set<CGWindowID> {
        Set(bars.values.map(\.panel).filter(\.isVisible).map { CGWindowID(max(0,$0.windowNumber)) })
    }
    var onLayout: () -> Void = {}
    private var indicatorAreas = [CGRect]()
    func indicatorsMoved(_ rectangles:[CGRect]) {
        guard indicatorAreas != rectangles else { return }
        indicatorAreas = rectangles
        updateObstacles()
    }
    private func updateObstacles() {
        for bar in bars.values {
            var occupied = indicatorAreas
            if popup.display == bar.layout.screen { occupied.append(popup.box) }
            if bar.obstacles != occupied { bar.obstacles = occupied }
        }
    }
    private var indicatorScreens = Set<String>()
    func holdingIndicator(on screen:String) -> Bool {
        guard let bar = bars[screen] else { return false }
        return indicatorScreens.contains(screen) && !bar.fullScreen && bar.layout.geometry.edge == .bottom
    }
    func holdIndicators(_ screens:Set<String>) {
        guard screens != indicatorScreens else { return }
        indicatorScreens = screens
        guard serving else { return }
        for bar in bars.values where holdingIndicator(on:bar.layout.screen) && !bar.shown { bar.show() }
        track()
    }
    private var expandedWidget: DockEntry?
    var applicationWindows: (DockBarState,Int,NSRunningApplication,Bool) -> Void = { _,_,_,_ in }

    init(hub: Hub) { self.hub = hub }

    func start() {
        guard updates.isEmpty else { return }
        DesktopWidgets.shared.start(self)
        switcher.bind(self)
        hub.inputSafety.$gate.map(\.pausesAccessibility).removeDuplicates()
            .sink { [weak self] paused in
                guard let self else { return }
                clearance.paused = paused
                switcher.pauseAccessibility(paused)
                if paused { nativeDock.stop() }
                if store.options.nativeMinimize { queue() }
            }.store(in:&updates)
        store.settings = { [weak self] in self?.openSettings(.dock) }
        store.displaySettings = { [weak self] in self?.openSettings($0) }
        store.$options.removeDuplicates().receive(on:DispatchQueue.main).sink { [weak self] _ in
            guard let self else { return }
            update()
        }.store(in:&updates)
        let center = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for:NSWorkspace.didLaunchApplicationNotification)
            .merge(with:workspace.publisher(for:NSWorkspace.didTerminateApplicationNotification))
            .receive(on:DispatchQueue.main).sink { [weak self] note in
                guard let self,store.options.nativeMinimize,
                      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.bundleIdentifier == "com.apple.dock" else { return }
                if note.name == NSWorkspace.didLaunchApplicationNotification { systemDock.dockDidLaunch() }
                nativeDock.stop()
                queue()
            }.store(in:&updates)
        center.publisher(for:NSMenu.didBeginTrackingNotification)
            .merge(with:center.publisher(for:NSMenu.didEndTrackingNotification))
            .sink { [weak self] event in
                guard let self,serving,let menu = event.object as? NSMenu else { return }
                let begins = event.name == NSMenu.didBeginTrackingNotification
                let point = NSEvent.mouseLocation
                for bar in bars.values { bar.menu(ObjectIdentifier(menu),began:begins,at:point) }
                track()
            }.store(in:&updates)
        NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didActivateApplicationNotification)
            .receive(on:DispatchQueue.main).sink { [weak self] _ in
                self?.clearance.connect()
                self?.checkDisplays()
                self?.queue()
            }.store(in:&updates)
        center.publisher(for:NSApplication.didChangeScreenParametersNotification)
            .merge(with:NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.activeSpaceDidChangeNotification))
            .receive(on:DispatchQueue.main).sink { [weak self] _ in
                self?.popup.hide(immediate:true)
                self?.switcher.end(immediate:true)
                self?.joinDesktops()
                self?.refreshSpaces()
                self?.update()
                self?.checkDisplays()
            }.store(in:&updates)
        hub.$language.dropFirst().receive(on:DispatchQueue.main).sink { [weak self] _ in
            DesktopWidgets.shared.refresh()
            self?.queue()
        }.store(in:&updates)
        store.$running.map { _ in () }.merge(with:store.$revision.map { _ in () },store.$trashFull.map { _ in () })
            .receive(on:DispatchQueue.main).sink { [weak self] _ in self?.queue() }.store(in:&updates)
        // A hidden Dock comes out to say something, and goes when it has said it.
        store.$message.removeDuplicates().dropFirst().receive(on:DispatchQueue.main).sink { [weak self] text in
            guard let self,serving else { return }
            if text != nil { for bar in bars.values where !bar.shown { bar.show() } }
            track()
        }.store(in:&updates)
        store.$previewing.dropFirst().receive(on:DispatchQueue.main).sink { [weak self] _ in self?.queue() }.store(in:&updates)
        hub.power.$battery.removeDuplicates().receive(on:DispatchQueue.main).sink { [weak self] power in
            guard let self,serving || !DesktopWidgets.shared.entries.isEmpty else { return }
            store.batteryPowered = power?.onAC == false
            store.updateEnergy()
        }.store(in:&updates)
        store.$batterySaver.removeDuplicates().receive(on:DispatchQueue.main).sink { [weak self] saving in
            guard let self else { return }
            hub.player.savingPower = saving
            if serving || !DesktopWidgets.shared.entries.isEmpty { sources() }
            if serving { switcher.refreshBadges() }
        }.store(in:&updates)
        store.$activePID.dropFirst().receive(on:DispatchQueue.main)
            .sink { [weak self] _ in self?.switcher.refreshBadges() }.store(in:&updates)
        popup.consumeEscape = { [weak self] responder in
            guard let self,expandedWidget?.widget == .terminal else { return false }
            return hub.widgets.terminal.handleEscape(responder)
        }
        popup.didOpen = { [weak self] in self?.updateObstacles(); self?.track() }
        popup.takesFiles = { [weak self] in [.shelf,.airdrop].contains(self?.expandedWidget?.widget) }
        popup.didClose = { [weak self] in
            guard let self else { return }
            updateObstacles()
            switcher.clearPreview()
            hub.widgets.dismiss()
            if expandedWidget?.widget == .terminal {
                hub.widgets.terminal.dismiss(keep:store.options.flag("terminal.keep",true))
            }
            expandedWidget = nil
            sources()
            track()
        }
        hub.$options.map(\.agents).removeDuplicates().receive(on:DispatchQueue.main).sink { [weak self] _ in
            self?.sources()
        }.store(in:&updates)
        NotificationCenter.default.publisher(for:.NSCalendarDayChanged)
            .receive(on:DispatchQueue.main).sink { [weak self] _ in
                guard let self,hub.widgets.visible.contains(.usage) else { return }
                hub.widgets.ledger.use(true,options:hub.options.agents)
            }.store(in:&updates)
        hub.agents.$usage.dropFirst().receive(on:DispatchQueue.main).sink { [weak self] _ in
            guard let self, hub.widgets.visible.contains(.usage) else { return }
            hub.widgets.ledger.use(true,options:hub.options.agents)
        }.store(in:&updates)
        update()
    }
    func openSettings(_ page: SettingsPage) {
        popup.hide(immediate:true)
        hub.settingsPage = page
        hub.openSettings()
    }
    var needsWindowRestore:Bool { clearance.needsRestore }
    func restoreWindowsBeforeExit() async { await clearance.restoreBeforeExit() }
    func shutdown() {
        updates.removeAll()
        DesktopWidgets.shared.shutdown()
        clearance.release()
        systemDock.exit()
        store.options.endSession()
        store.flush()
        store.icons.finish()
        stop()
        hub.widgets.shutdown(hub)
    }
    private func stop() {
        serving = false
        nativeDock.stop()
        if store.nativeStatus != .off { store.nativeStatus = .off }
        switcher.visible(false)
        // While the display sleeps the windows keep their size. Growing and shrinking again would be seen.
        if !resting { clearance.release() }
        switcher.stop()
        pendingLayout?.cancel()
        screenCheck?.cancel(); screenCheck = nil; covered.removeAll(); alone.removeAll(); checksFullScreen = false
        leave?.cancel(); leave = nil
        if !DesktopWidgets.shared.ownsPopup { popup.hide(immediate:true) }
        for bar in bars.values { bar.hide(immediate:true) }
        bars.removeAll()
        reserve()
        for token in monitors { NSEvent.removeMonitor(token) }
        monitors.removeAll()
        store.stop()
    }
    private func queue() {
        guard serving else { return }
        pendingLayout?.cancel()
        pendingLayout = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(22)) } catch { return }
            self?.update()
        }
    }
    /// The Dock belongs on every desktop. If macOS keeps it on another one, a new window takes its place.
    private func joinDesktops() {
        for (key,bar) in bars where bar.panel.isVisible {
            bar.panel.joinDesktops()
            guard !bar.panel.isOnActiveSpace else { continue }
            bar.hide(immediate:true)
            bars[key] = nil
        }
    }
    private func refreshSpaces() {
        alone = checksFullScreen ? DockPresence.alone(DockPresence.spaces(),on:Set(NSScreen.screens.map(\.dockKey))):[]
    }
    private func checkDisplays(click:Bool = false) {
        guard serving,checksFullScreen else {
            screenCheck?.cancel();screenCheck = nil
            covered.removeAll();alone.removeAll()
            return
        }
        guard displayProbe.begin(at:ProcessInfo.processInfo.systemUptime,click:click) else { return }
        screenCheck?.cancel()
        // Wait for the Space transition. Ordinary icon updates, pointer
        // movement and animation frames never query the window server.
        // Some players and browsers fill the display without a Space of
        // their own and tell nobody, so a look follows every two seconds.
        // One costs a tenth of a millisecond.
        screenCheck = Task { [weak self] in
            var pause = 240
            while true {
                do { try await Task.sleep(for:.milliseconds(pause),tolerance:.milliseconds(pause/4)) } catch { return }
                pause = pause < 1000 ? pause+360:2000
                let screens = Dictionary(NSScreen.screens.map { ($0.dockKey,WindowSystem.display($0)) },
                                         uniquingKeysWith:{ a,_ in a })
                let next = await Task.detached(priority:.utility) {
                    (DockPresence.covered(screens,by:DockPresence.visibleBounds(Array(screens.values))),DockPresence.alone(DockPresence.spaces(),on:Set(screens.keys)))
                }.value
                guard !Task.isCancelled,let self,self.serving else { return }
                if next != (covered,alone) {
                    (covered,alone) = next
                    update()
                }
                for bar in bars.values { bar.panel.joinDesktops() }
            }
        }
    }
    private func syncNativeDock(primary:NSScreen?) -> NativeDockLayout.Status {
        guard store.options.nativeMinimize,let primary,let bar = bars[primary.dockKey],
              bar.layout.geometry.edge == SystemDock.orientation else {
            nativeDock.stop()
            systemDock.refresh(store,hasPanel:true)
            return store.options.nativeMinimize ? .otherEdge:.off
        }
        guard !hub.inputSafety.gate.pausesAccessibility,AXIsProcessTrusted() else {
            nativeDock.stop()
            systemDock.refresh(store,hasPanel:true,plan:systemDock.applied)
            return .access
        }
        guard bar.carry == nil else { return store.nativeStatus }
        let targets = NativeDockTargets(bar.layout,display:primary.frame,apps:store.running)
        systemDock.refresh(store,hasPanel:true,plan:targets.plan) { [weak self] in self?.update() }
        guard let applied = systemDock.applied,targets.plan != nil else {
            nativeDock.stop()
            return .unavailable
        }
        guard let process = NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock").first(where:{
            !$0.isTerminated && $0.bundleURL?.path == "/System/Library/CoreServices/Dock.app"
        }) else { nativeDock.stop();return .measuring }
        let request = NativeDockMonitor.Request(pid:process.processIdentifier,apps:store.running.map(\.processIdentifier),
                                                display:primary.frame,edge:bar.layout.geometry.edge,plan:applied)
        nativeDock.refresh(request) { [weak self] in self?.queue() }
        if let row = nativeDock.row { return row.status(for:targets.running) }
        return nativeDock.unavailable ? .unavailable:.measuring
    }

    func update() {
        let screens = NSScreen.screens
        let options = store.options
        let keys = options.targetDisplays(screens.map { ($0.dockKey,$0.internalPanel) })
        let targets = keys.compactMap { key in screens.first { $0.dockKey == key } }
        DesktopWidgets.shared.refresh()
        syncWidgetSettings(hasTarget: !targets.isEmpty)
        guard options.enabled, !resting, !targets.isEmpty else {
            // Sleep and transient display changes keep the existing lease.
            if !options.enabled || (!screens.isEmpty && targets.isEmpty) {
                systemDock.refresh(store,hasPanel:false)
            }
            stop()
            return
        }
        if !serving { serving = true; store.start(); listen() }
        if checksFullScreen != options.hideInFullScreen {
            checksFullScreen = options.hideInFullScreen
            refreshSpaces()
            checkDisplays()
        }
        store.updateEnergy()
        switcher.refreshBadges()
        var rendered = Set<String>()
        var reserved:[String:WindowClearance] = [:]
        for screen in targets {
            let key = screen.dockKey
            let full = options.hideInFullScreen && (covered.contains(key) || alone.contains(key) ||
                (screens.count == 1 && NSApp.currentSystemPresentationOptions.contains(.fullScreen)))
            rendered.insert(key)
            var profile = options.profile(on:key)
            if let preview = store.previewing,profile.id == options.selected { profile.theme = preview }
            let edge = options.locations[key]?.edge ?? options.edge
            let carry = bars[key]?.carry
            var layout = DockLayout(screen:key,area:store.area(screen),edge:edge,profile:profile,
                                    slots:store.slots(carry?.applied(to:profile) ?? profile,catalog:hub.apps),options:options)
            if carry != nil,let span = bars[key]?.carriedSpan { layout.room = max(0,(span-layout.geometry.span)/2) }
            if profile.theme.optical { layout.wallpaper = DockBackdrop.desktop(screen,layout.geometry.box) }
            let bar: DockBarState
            if let old = bars[key] {
                if popup.display == key && (old.layout.geometry.box != layout.geometry.box || old.layout.profile.id != profile.id) {
                    popup.hide(immediate:true)
                }
                popup.updateTheme(profile.theme,on:key)
                old.layout = layout
                bar = old
            } else {
                bar = DockBarState(layout,owner:self)
                bars[key] = bar
            }
            // Mission Control brings the Dock of macOS on a level of its own, and there ours covers what is left of it.
            // While macOS keeps its Dock, ours stays below, otherwise nobody could reach it.
            let level = options.flag("dock.system") ? NSWindow.Level(rawValue:Int(CGWindowLevelForKey(.dockWindow))+1):.floating
            if bar.panel.level != level { bar.panel.level = level }
            let entered = full && !bar.fullScreen
            bar.fullScreen = full
            if entered {
                if popup.display == key { popup.hide(immediate:true) }
                bar.hide(immediate:false)
            }
            else if (!options.autoHide && !full) || bar.shown || holdingIndicator(on:key) { bar.show() }
            if !options.autoHide && options.flag("dock.reserve") {
                let amount = layout.geometry.cross+10
                reserved[key] = WindowClearance(bounds:DockClearance.coords(layout.area),edge:edge,amount:amount)
            }
        }
        let status = syncNativeDock(primary:screens.first.flatMap { rendered.contains($0.dockKey) ? $0:nil })
        if store.nativeStatus != status { store.nativeStatus = status }
        clearance.update(reserved)
        for key in Set(bars.keys).subtracting(rendered) {
            if popup.display == key { popup.hide(immediate:true) }
            bars.removeValue(forKey:key)?.hide(immediate:true)
        }
        track()
        reserve()
    }
    func desktopSourcesChanged() {
        syncWidgetSettings(hasTarget: serving)
        sources()
    }
    // Occlusion changes polling demand only, never mixer, timers or terminal ownership.
    func desktopVisibilityChanged() { sources() }
    private func syncWidgetSettings(hasTarget: Bool) {
        let pins = DesktopWidgets.shared.pins
        hub.widgets.sync(hub,desktop:pins)
        // A temporarily hidden pin still owns the mixer. Releasing the route
        // on display sleep or during a presentation would raise the volume.
        func mixer(_ entry: DockEntry) -> Bool { entry.widget == .volume || entry.widget == .output }
        guard !pins.contains(where: { mixer($0.entry) }) else { return }
        let options = store.options
        if options.enabled, hasTarget || resting || NSScreen.screens.isEmpty,
           options.profiles.contains(where: { $0.items.contains(where: mixer) }) { return }
        hub.widgets.audio.mix.finish()
    }
    private func sources() {
        var entries = DesktopWidgets.shared.entries
        let hasDesktop = !entries.isEmpty
        if serving {
            for bar in bars.values where bar.shown {
                entries.append(contentsOf:bar.layout.slots.compactMap(\.entry).filter { $0.kind == .widget })
            }
            // What was changed in the open card counts, and not how the tile was when it opened.
            if let open = expandedWidget, !entries.contains(where:{ $0.id == open.id }) {
                entries.append(store.options.profiles.flatMap(\.items).first { $0.id == open.id } ?? open)
            }
        }
        if hasDesktop && serving {
            var seen = Set<UUID>()
            entries = entries.filter { seen.insert($0.id).inserted }
        }
        store.trash.use(serving && store.options.showTrash && store.options.flag("trash.status") &&
            bars.values.contains { bar in bar.shown && bar.layout.slots.contains { $0.role == .trash } })
        hub.power.inDock = (serving || hasDesktop) && (store.options.energy || expandedWidget?.widget?.monitor == true ||
            entries.contains(where:{ $0.widget == .battery }))
        store.local.use(Set(entries.compactMap(\.localID)),saving:store.batterySaver)
        hub.widgets.update(entries.filter { $0.widget != nil },hub:hub,expanded:expandedWidget?.widget?.monitor == true,
                           switchesOpen:expandedWidget?.widget == .switches)
    }
    func reserve() {
        sources()
        switcher.visible(serving && bars.values.contains(where:{ $0.shown }))
        var areas = [String:CGRect]()
        for (key,bar) in bars where bar.shown && bar.layout.geometry.edge == .bottom {
            areas[key] = bar.layout.geometry.box
        }
        let primary = NSScreen.screens.first?.dockKey
        let requested = store.options.preferences["pet.screen"]
        let chosen = [requested,primary].compactMap { $0 }.first { areas[$0] != nil } ?? areas.keys.sorted().first
        var resident:DockPet?
        for (key,bar) in bars {
            let theme = bar.layout.profile.theme
            let follow = store.options.pet == .automatic
            let supported = !follow || [.coffee,.winter,.rain].contains(theme)
            let pet: DockPet = key == chosen && supported ? store.options.pet.resolved(for:theme):.off
            if bar.mascot != pet {
                bar.mascot = pet
                bar.friendBox = .null
                bar.friendTrack = nil
                bar.friendFrame = nil
                bar.friendHover = false
            }
            if pet != .off { resident = pet }
        }
        updateObstacles()
        store.care.visible(store.options.flag("pet.care",true) ? resident:nil)
        let themes = bars.filter { areas[$0.key] != nil }.mapValues { $0.layout.profile.theme }
        if store.reservedFrames != areas || store.reservedThemes != themes {
            store.reservedFrames = areas
            store.reservedThemes = themes
            onLayout()
        }
    }
    private func listen() {
        let moves: NSEvent.EventTypeMask = [.mouseMoved,.leftMouseDown,.leftMouseDragged,.rightMouseDragged,.leftMouseUp]
        if let m = NSEvent.addGlobalMonitorForEvents(matching:moves,handler:{ [weak self] event in self?.track(event) }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching:moves,handler:{ [weak self] e in
            guard let self else { return e }
            let taken = carrier.takes(e)
            track(e)
            return taken ? nil:e
        }) { monitors.append(m) }
    }
    /// Every place that a carried icon can take, with its middle on the display.
    func stops(for carry:DockCarry,in bar:DockBarState) -> [DockCarry.Stop] {
        let now = bar.layout, options = store.options
        // Pin a running app once, not once per position. Existing pins already
        // have a complete row in the bar, including the overflow menu.
        let slots:[DockSlot], geometry:DockGeometry
        if carry.pinned {
            slots = now.slots.filter { $0.role != .more } + now.overflow
            geometry = now.geometry
        } else {
            var pin = carry
            pin.place = .at(0)
            slots = store.slots(pin.applied(to:now.profile),catalog:hub.apps,allowLoading:false)
            geometry = DockGeometry(area:now.area,edge:now.geometry.edge,size:options.size,length:options.length,
                                    zoom:options.magnification,hover:options.hover,spans:slots.map(\.width))
        }
        guard let index = slots.firstIndex(where:{ $0.id == carry.entry.id.uuidString }),
              let first = slots.firstIndex(where:\.pinned) else { return [] }
        let grouped = options.flag("groupRunning") && slots.contains { $0.pinned && ($0.divider || $0.entry?.kind == .widget) }
        let variableTail = options.showTrash && !options.showAdd && slots.contains { $0.pinned && $0.divider }
        var stops:[DockCarry.Stop]
        if geometry.missing == 0 && !grouped && !variableTail {
            stops = DockCarry.stops(in:geometry,items:first..<(first+now.profile.items.count+(carry.pinned ? 0:1)),carrying:index)
        } else {
            // Overflow and automatic separators can change the tray length.
            // Recompute those geometries using already resolved slots only.
            let extra = slots.filter { $0.role == .running }
            let fixed = slots.filter { $0.role == .finder || $0.role == .workspace }
            let others = slots.filter { $0.pinned && $0.id != slots[index].id }
            stops = (0...others.count).compactMap { i in
                var row = fixed + others
                row.insert(slots[index],at:fixed.count+i)
                store.arrange(&row,running:extra)
                let g = DockGeometry(area:now.area,edge:geometry.edge,size:options.size,length:options.length,
                                     zoom:options.magnification,hover:options.hover,spans:row.map(\.width))
                guard let at = row.firstIndex(where:{ $0.id == slots[index].id }),at < g.count else { return nil }
                return .init(place:.at(i),middle:g.edge.vertical ? g.box.maxY-g.center(at):g.box.minX+g.center(at))
            }
        }
        if !carry.pinned,let at = now.slots.firstIndex(where:{ $0.id == carry.slot }) {
            let point = now.point(now.geometry.center(at),lift:0)
            stops.append(.init(place:.home,middle:geometry.edge.vertical ? point.y:point.x))
        }
        return stops
    }
    func track(_ event:NSEvent? = nil) {
        guard serving,!capturing else { return }
        if event?.type == .leftMouseDown { switcher.cancelPreviewRead() }
        // The click may have been the one that fills the display.
        if checksFullScreen,event?.type == .leftMouseUp { checkDisplays(click:true) }
        let point = NSEvent.mouseLocation
        for bar in bars.values {
            if event?.type == .leftMouseUp { bar.endDrag() }
            if event?.type == .leftMouseDragged && (bar.pointer != nil || bar.layout.geometry.contains(point)) { bar.beginDrag() }
            bar.track(point)
        }
        if popup.hover, let screen = popup.display, let bar = bars[screen],
           !popup.box.insetBy(dx:-6,dy:-6).contains(point), bar.pointer == nil, !bar.interacting {
            if leave == nil {
                leave = Task { [weak self] in
                    do { try await Task.sleep(for:.milliseconds(300)) } catch { return }
                    guard let self else { return }
                    leave = nil
                    if popup.hover { popup.hide() }
                }
            }
        } else { leave?.cancel(); leave = nil }
    }

    func useWidget(_ entry:DockEntry) {
        expandedWidget = entry
        // Rendering previews or opening a settings page never starts a
        // shell. Only a click or the configured shortcut reaches here.
        if entry.widget == .terminal,store.options.enabled || DesktopWidgets.shared.ownsPopup {
            hub.widgets.terminal.start(store.options.preferences)
        }
        sources()
    }
    func summon(_ widget:DockWidget) {
        guard !resting,!capturing,let screen = NSScreen.screens.first(where:{ $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        if widget == .terminal {
            guard store.options.enabled,store.options.profiles.contains(where:{ $0.items.contains(where:{ $0.widget == .terminal }) }) else { return }
            if expandedWidget?.widget == .terminal,popup.showing { popup.hide(); return }
        }
        let bar = bars[screen.dockKey]
        if let bar,let i = bar.layout.slots.firstIndex(where:{ $0.entry?.widget == widget }) {
            bar.show()
            activate(bar.layout.slots[i],at:i,in:bar)
            return
        }
        let p = store.options.profile(on:screen.dockKey)
        let entry = p.items.first(where:{ $0.widget == widget }) ?? .widget(widget)
        let source = bar?.layout.geometry.box ?? CGRect(x:screen.visibleFrame.midX-25,y:store.area(screen).minY,width:50,height:5)
        let size = widget.popupSize(for:hub)
        let yes = popup.show("key-"+widget.rawValue,display:screen.dockKey,screen:store.area(screen),size:size,source:source,
                             edge:bar?.layout.geometry.edge ?? .bottom,theme:store.popupTheme(on:screen.dockKey),style:store.options.popover,
                             tray:bar?.shown == true ? bar?.layout.geometry.box:nil,animate:hub.options.behavior.animations) {
            DockWidgetPanel(hub:hub,store:store,entry:entry,widget:widget,profile:p.id,configure:{ [weak self] in
                self?.store.options.selected = p.id; self?.store.editing = entry.id; self?.openSettings(.dockSpaces)
            },close:{ [weak self] in self?.popup.hide() })
        }
        if yes { useWidget(entry) }
    }

    func present<V:View>(from bar: DockBarState, at i:Int, size: CGSize, hover: Bool = false,
                         @ViewBuilder content: () -> V) {
        let spec = bar.layout
        guard spec.slots.indices.contains(i) else { return }
        let g = spec.geometry
        let item = spec.slots[i]
        popup.show(item.id,display:spec.screen,screen:spec.area,size:size,source:g.anchor(i),edge:g.edge,
                   theme:spec.profile.theme,style:store.options.popover,hover:hover,tray:g.box,animate:hub.options.behavior.animations,content:content)
    }
}
