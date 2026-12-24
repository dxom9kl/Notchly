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
    var frame: CGRect {
        let g = geometry
        let extra = (g.amplification*g.unit*1.9).rounded(.up)+8
        let cross = (g.amplification*g.unit*1.16).rounded(.up)+(g.edge.vertical ? 174:45)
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
        let g = DockGeometry(area:area,edge:edge,size:options.size,length:options.length,zoom:options.magnification,spans:slots.map(\.width))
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
    func axis(_ point: CGPoint) -> CGFloat { geometry.edge.vertical ? geometry.box.maxY-point.y:point.x-geometry.box.minX }
}

@MainActor
final class DockBarState: ObservableObject {
    let panel = DockPanel()
    @Published var layout: DockLayout
    @Published var pointer: CGFloat?
    @Published var keyboardApp:pid_t?
    var keyboardPoint: CGFloat? {
        guard let keyboardApp,let i = layout.slots.firstIndex(where:{ $0.app?.processIdentifier == keyboardApp }) else { return nil }
        return layout.geometry.center(i)
    }
    @Published var shown = false
    @Published var reaction: TimeInterval = 0
    @Published var impact: CGFloat = 0.5
    @Published var mascot:DockPet = .off
    var friendBox = CGRect.null
    @Published var friendHover = false
    @Published var cityLights = true
    @Published var snowCleared: TimeInterval = 0
    var hoverIndex: Int?
    var fullScreen = false
    var menuOpen = false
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
        if !panel.isVisible {
            panel.ignoresMouseEvents = true
            panel.present(DockBarView(state:self,store:owner.store,hub:owner.hub),at:layout.frame)
        } else if panel.frame != layout.frame { panel.setFrame(layout.frame,display:true) }
        if !shown { shown = true; owner.reserve() }
    }
    func hide(immediate: Bool) {
        conceal?.cancel(); conceal = nil
        reveal?.cancel(); reveal = nil
        hover?.cancel()
        pointer = nil; hoverIndex = nil
        shown = false
        panel.ignoresMouseEvents = true
        owner?.reserve()
        hiding?.cancel()
        if immediate {
            isAtEdge = false; panel.clear()
        } else {
            hiding = Task { [weak self] in
                do { try await Task.sleep(for:.milliseconds(235)) } catch { return }
                self?.panel.clear()
            }
        }
    }
    func react(at fraction: CGFloat, background:Bool = false) {
        if background {
            if layout.profile.theme == .rain { cityLights.toggle() }
            if layout.profile.theme == .winter { snowCleared = Date.timeIntervalSinceReferenceDate }
        }
        impact = min(1,max(0,fraction))
        reaction = Date.timeIntervalSinceReferenceDate
        reacted?.cancel()
        reacted = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(3.2)) } catch { return }
            self?.reaction = 0
        }
    }
    func track(_ point: CGPoint) {
        guard let owner else { return }
        let options = owner.store.options
        let edge = layout.atEdge(point)
        let kept = owner.popup.display == layout.screen || menuOpen || keyboardApp != nil
        if !shown && (options.autoHide || fullScreen) {
            if edge && !isAtEdge {
                if options.immediate { show() }
                else {
                    reveal = Task { [weak self] in
                        do { try await Task.sleep(for:.milliseconds(150)) } catch { return }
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
        let overPet = mascot != .off && friendBox.contains(point)
        if overPet != friendHover { friendHover = overPet }
        let near = g.box.insetBy(dx:-3,dy:-3).contains(point)
        var inside = near || overPet
        if !near && pointer != nil {
            // Holding the pointer over a raised icon keeps the row open.
            let reach = 7+g.amplification*g.unit
            let expanded = g.box.insetBy(dx:g.edge.vertical ? -reach:-5,dy:g.edge.vertical ? -5:-reach)
            inside = expanded.contains(point) && layout.frame.contains(point)
        }
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        if (options.autoHide || fullScreen) && !inside && !edge && !kept {
            if conceal == nil {
                conceal = Task { [weak self] in
                    do { try await Task.sleep(for:.milliseconds(485)) } catch { return }
                    self?.hide(immediate:false)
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
            if keyboardApp == nil,let index, layout.slots.indices.contains(index),let app = layout.slots[index].app, options.flag("windows.hover",true) {
                let delay = options.hoverDelay
                hover = Task { [weak self] in
                    do { try await Task.sleep(for:.seconds(delay)) } catch { return }
                    guard let self, let owner = self.owner, !menuOpen, !owner.popup.showing || owner.popup.hover,
                          layout.slots.indices.contains(index),layout.slots[index].app == app else { return }
                    owner.applicationWindows(self, index, app, true)
                }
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
    private let clearance = DockClearance()
    lazy var switcher = WindowSwitcher(store)
    private(set) var bars = [String:DockBarState]()
    private var updates = Set<AnyCancellable>()
    private var monitors = [Any]()
    private var pendingLayout: Task<Void,Never>?
    private var leave: Task<Void,Never>?
    private var serving = false
    var resting = false { didSet { if oldValue != resting { update() } } }
    var capturing = false { didSet { if oldValue != capturing { update() } } }
    var onLayout: () -> Void = {}
    private var expandedWidget: DockEntry?
    var applicationWindows: (DockBarState,Int,NSRunningApplication,Bool) -> Void = { _,_,_,_ in }

    init(hub: Hub) { self.hub = hub }

    func start() {
        guard updates.isEmpty else { return }
        switcher.bind(self)
        store.settings = { [weak self] in self?.openSettings(.dock) }
        store.displaySettings = { [weak self] in self?.openSettings($0) }
        store.$options.removeDuplicates().receive(on:DispatchQueue.main).sink { [weak self] _ in
            guard let self else { return }
            update()
        }.store(in:&updates)
        let center = NotificationCenter.default
        NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didActivateApplicationNotification)
            .receive(on:DispatchQueue.main).sink { [weak self] _ in
                self?.clearance.connect()
                self?.queue()
            }.store(in:&updates)
        center.publisher(for:NSApplication.didChangeScreenParametersNotification)
            .merge(with:NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.activeSpaceDidChangeNotification))
            .receive(on:DispatchQueue.main).sink { [weak self] _ in
                self?.popup.hide(immediate:true)
                self?.update()
            }.store(in:&updates)
        hub.$language.dropFirst().receive(on:DispatchQueue.main).sink { [weak self] _ in self?.queue() }.store(in:&updates)
        store.$running.map { _ in () }.merge(with:store.$revision.map { _ in () },store.$trashFull.map { _ in () })
            .receive(on:DispatchQueue.main).sink { [weak self] _ in self?.queue() }.store(in:&updates)
        store.$previewing.dropFirst().receive(on:DispatchQueue.main).sink { [weak self] _ in self?.queue() }.store(in:&updates)
        hub.power.$state.dropFirst().receive(on:DispatchQueue.main).sink { [weak self] _ in
            guard let self, serving else { return }
            let previous = store.batterySaver
            store.updateEnergy()
            if previous != store.batterySaver { sources();switcher.refreshBadges() }
        }.store(in:&updates)
        store.$activePID.dropFirst().receive(on:DispatchQueue.main)
            .sink { [weak self] _ in self?.switcher.refreshBadges() }.store(in:&updates)
        popup.didClose = { [weak self] in
            guard let self else { return }
            switcher.clearPreview()
            hub.widgets.dismiss()
            expandedWidget = nil
            sources()
            track()
        }
        hub.$options.map(\.agents).removeDuplicates().receive(on:DispatchQueue.main).sink { [weak self] _ in
            self?.sources()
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
    func shutdown() {
        updates.removeAll()
        systemDock.exit()
        store.flush()
        store.icons.finish()
        stop()
        hub.widgets.shutdown(hub)
    }
    private func stop() {
        serving = false
        switcher.visible(false)
        clearance.release()
        switcher.stop()
        pendingLayout?.cancel()
        leave?.cancel()
        popup.hide(immediate:true)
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
    private func update() {
        systemDock.refresh(store)
        hub.widgets.sync(hub)
        let options = store.options
        guard options.enabled, !resting, !capturing else { stop(); return }
        if !serving { serving = true; store.start(); listen() }
        store.updateEnergy()
        switcher.refreshBadges()
        let screens = NSScreen.screens
        let primary = screens.first?.dockKey
        let allowed = screens.filter {
            options.shows(screen:$0.dockKey,main:$0.dockKey == primary,builtIn:$0.internalPanel)
        }
        let targets = allowed.isEmpty ? Array(screens.prefix(1)) : allowed
        var rendered = Set<String>()
        var reserved:[String:WindowClearance] = [:]
        for screen in targets {
            // In a full-screen space macOS removes the menu inset. Respect
            // autohiding menu bars in a regular space.
            let full = options.hideInFullScreen && NSApp.currentSystemPresentationOptions.contains(.fullScreen)
                && screen.visibleFrame.maxY >= screen.frame.maxY-1
            let key = screen.dockKey
            rendered.insert(key)
            var profile = options.profile(on:key)
            if let preview = store.previewing,profile.id == options.selected { profile.theme = preview }
            let edge = options.locations[key]?.edge ?? options.edge
            var layout = DockLayout(screen:key,area:screen.visibleFrame,edge:edge,profile:profile,
                                    slots:store.slots(profile,catalog:hub.apps),options:options)
            if profile.theme.optical { layout.wallpaper = DockBackdrop.desktop(screen,layout.geometry.box) }
            let bar: DockBarState
            if let old = bars[key] {
                if popup.display == key && (old.layout.geometry.box != layout.geometry.box || old.layout.profile.id != profile.id) {
                    popup.hide(immediate:true)
                }
                old.layout = layout
                bar = old
            } else {
                bar = DockBarState(layout,owner:self)
                bars[key] = bar
            }
            let entered = full && !bar.fullScreen
            bar.fullScreen = full
            if entered { bar.hide(immediate:true) }
            else if (!options.autoHide && !full) || bar.shown { bar.show() }
            if !options.autoHide && !full && options.flag("dock.reserve") {
                let amount = layout.geometry.cross+10
                reserved[key] = WindowClearance(bounds:DockClearance.coords(screen.visibleFrame),edge:edge,amount:amount)
            }
        }
        clearance.update(reserved)
        for key in Set(bars.keys).subtracting(rendered) {
            if popup.display == key { popup.hide(immediate:true) }
            bars.removeValue(forKey:key)?.hide(immediate:true)
        }
        track()
        reserve()
    }
    private func sources() {
        var entries:[DockEntry] = []
        if serving {
            for bar in bars.values where bar.shown {
                entries.append(contentsOf:bar.layout.slots.compactMap(\.entry).filter { $0.kind == .widget })
            }
            if let entry = expandedWidget, !entries.contains(where:{ $0.id == entry.id }) { entries.append(entry) }
        }
        store.local.use(Set(entries.compactMap(\.localID)),saving:store.batterySaver)
        hub.widgets.update(entries.filter { $0.widget != nil },hub:hub,expanded:expandedWidget?.widget?.monitor == true)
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
                bar.friendHover = false
            }
            if pet != .off { resident = pet }
        }
        store.care.visible(store.options.flag("pet.care",true) ? resident:nil)
        if store.reservedFrames != areas { store.reservedFrames = areas; onLayout() }
    }
    private func listen() {
        let moves: NSEvent.EventTypeMask = [.mouseMoved,.leftMouseDragged,.rightMouseDragged]
        if let m = NSEvent.addGlobalMonitorForEvents(matching:moves,handler:{ [weak self] _ in self?.track() }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching:moves,handler:{ [weak self] e in self?.track(); return e }) { monitors.append(m) }
    }
    func track() {
        guard serving else { return }
        let point = NSEvent.mouseLocation
        for bar in bars.values { bar.track(point) }
        if popup.hover, let screen = popup.display, let bar = bars[screen],
           !popup.box.insetBy(dx:-6,dy:-6).contains(point), bar.pointer == nil {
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
        sources()
    }
    func summon(_ widget:DockWidget) {
        guard !resting,!capturing,let screen = NSScreen.screens.first(where:{ $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let bar = bars[screen.dockKey]
        if let bar,let i = bar.layout.slots.firstIndex(where:{ $0.entry?.widget == widget }) {
            bar.show()
            activate(bar.layout.slots[i],at:i,in:bar)
            return
        }
        let p = store.options.profile(on:screen.dockKey)
        let entry = p.items.first(where:{ $0.widget == widget }) ?? .widget(widget)
        let source = bar?.layout.geometry.box ?? CGRect(x:screen.visibleFrame.midX-25,y:screen.visibleFrame.minY,width:50,height:5)
        let size = widget == .terminal ? DockTerminal.size(store.options.preferences):widget.popupSize
        let yes = popup.show("key-"+widget.rawValue,display:screen.dockKey,screen:screen.visibleFrame,size:size,source:source,
                             edge:bar?.layout.geometry.edge ?? .bottom,theme:p.theme,style:store.options.popover,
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
