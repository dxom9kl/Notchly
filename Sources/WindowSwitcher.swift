import AppKit
import SwiftUI
import Combine

@MainActor
final class WindowSelection: ObservableObject {
    @Published var nav: WindowNavigator {
        didSet { if oldValue.selection?.pid != nav.selection?.pid { moved() } }
    }
    @Published var opening:DockOpening?
    @Published var panelFrame:CGRect?
    @Published var tip:CGFloat?
    @Published var tipEdge = DockEdge.bottom
    @Published var leaving = false
    var theme = DockTheme.glass
    var moved: () -> Void = {}
    @Published var hint: String?
    let preferences: WindowPreferences
    let images: WindowImages
    private var icons: [pid_t:NSImage]
    var loadIcon: ((pid_t) -> NSImage?)?
    func icon(_ pid:pid_t) -> NSImage? {
        if let cached = icons[pid] { return cached }
        let image = loadIcon?(pid)
        icons[pid] = image
        return image
    }
    var choose: (DesktopWindow) -> Void = { _ in }
    var dismiss: () -> Void = {}
    var settings: () -> Void = {}
    var minimize: (DesktopWindow,NSImage?) -> Void = { _,_ in }
    private(set) var processing = false
    private var ended = false
    var acceptsRelease = true
    private var details: Task<Void,Never>?
    init(_ items:[DesktopWindow],preferences:WindowPreferences,icons:[pid_t:NSImage],preview:[CGWindowID:NSImage] = [:]) {
        self.preferences = preferences
        self.icons = icons
        images = WindowImages(preferences.thumbnails,preview:preview)
        nav = WindowNavigator(windows:items)
    }
    func refreshDetails(_ rows:[DesktopWindow],in screen:CGRect,pid:pid_t?) {
        guard AXIsProcessTrusted() else { return }
        details?.cancel()
        let priority = Task.detached(priority:.userInitiated) { WindowSystem.updated(rows) }
        details = Task { [weak self] in
            let next = await withTaskCancellationHandler { await priority.value } onCancel:{ priority.cancel() }
            guard let self,!Task.isCancelled,!processing else { return }
            let currentIDs = Set(nav.windows.map(\.id))
            let initially = Set(preferences.filter.apply(rows,screen:screen,pid:pid).map(\.id))
            let dismissed = initially.subtracting(currentIDs)
            nav.replaceWindows(preferences.filter.apply(next,screen:screen,pid:pid).filter { !dismissed.contains($0.id) })
        }
    }
    func clear() {
        ended = true
        details?.cancel(); details = nil
        images.clear()
    }
    func perform(_ command:WindowSystem.Operation, _ window:DesktopWindow? = nil) {
        guard !processing,!ended,let item = window ?? nav.selection,
              nav.windows.contains(where:{ $0.id == item.id }) else { return }
        acceptsRelease = false
        if command == .raise { choose(item); return }
        if command != .quit && !AXIsProcessTrusted() {
            hint = tr("Ця дія потребує Універсального доступу.","This action needs Accessibility access.")
            return
        }
        processing = true
        hint = nil
        let snapshot = command == .minimize && preferences.minimize != .system && preferences.thumbnails
            ? item.number.flatMap { images.images[$0] }:nil
        let started = ProcessInfo.processInfo.systemUptime
        Task { [self] in
            let ok = await WindowSystem.perform(command,item) { [self] target in
                guard !ended,snapshot != nil,ProcessInfo.processInfo.systemUptime-started < 0.7 else { return }
                minimize(target,snapshot)
            }
            processing = false
            guard !ended else { return }
            guard ok else {
                if let app = NSRunningApplication(processIdentifier:item.pid),!app.isTerminated {
                    let active = await Task.detached(priority:.userInitiated) { WindowSystem.read([app]) }.value
                    if !active.contains(where:{ $0.id == item.id }) { nav.remove(item.id) }
                } else { nav.remove(item.id,quitting:item.pid) }
                guard !ended else { return }
                if nav.windows.isEmpty { dismiss(); return }
                hint = tr("Не вдалося визначити доступне вікно.","Couldn't identify an available window.")
                return
            }
            if command == .minimize,preferences.filter.minimized,
               let index = nav.windows.firstIndex(where:{ $0.id == item.id }) {
                nav.windows[index].minimized.toggle()
            } else {
                nav.remove(item.id,quitting:command == .quit ? item.pid:nil)
            }
            if nav.windows.isEmpty { dismiss() }
        }
    }
}

@MainActor
final class WindowSwitcher {
    weak var dock: DockController?
    private let panel = DockPanel(input:true,raised:true)
    private var current: WindowSelection?
    private var samples: WindowSelection?
    private var previewRead:Task<Void,Never>?
    private var activation:Task<Void,Never>?
    private var tokens = [Any]()
    private var pending:WindowStart?
    private var reading:Task<Void,Never>?
    private var pressing: Task<Void,Never>?
    private var opening: Task<Void,Never>?
    private var clearing: Task<Void,Never>?
    private var refreshTask: Task<Void,Never>?
    private var barShowing = false
    func visible(_ value: Bool) {
        if barShowing != value {
            barShowing = value
            refreshBadges()
        }
    }
    private var enabledHold: NSEvent.ModifierFlags?
    private var sourceScreen: NSScreen?
    let store: DockStore

    init(_ store:DockStore) { self.store = store }
    private var prefs: WindowPreferences { WindowPreferences(store.options.preferences) }

    func bind(_ dock:DockController) {
        self.dock = dock
        store.toggleWindows = { [weak self] in self?.toggle() }
        store.refreshWindows = { [weak self] in self?.refreshBadges() }
        dock.applicationWindows = { [weak self] bar,i,app,automatic in self?.preview(app,at:i,bar:bar,automatic:automatic) }
    }
    private var accessPaused = false
    func pauseAccessibility(_ value:Bool) {
        guard accessPaused != value else { return }
        accessPaused = value
        if value { settingsChanged() }
        refreshBadges()
    }
    func refreshBadges() {
        refreshTask?.cancel()
        guard barShowing,store.options.enabled else { return }
        let badges = !accessPaused && store.options.showBadges && AXIsProcessTrusted()
        let count = store.options.wantsWindowCount
        let extras = store.options.showRunning && store.options.flag("accessories")
        if !badges && !store.appBadges.isEmpty { store.appBadges = [:] }
        if !count && !store.windowCounts.isEmpty { store.windowCounts = [:] }
        if !extras { store.includeWindows([]) }
        guard badges || count || extras else { return }
        let apps = store.running
        let paths = badges ? Dictionary(apps.compactMap { app in app.bundleURL.map { ($0.path,app.processIdentifier) } },uniquingKeysWith:{ a,_ in a }):[:]
        let other = extras ? NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .accessory && $0 != NSRunningApplication.current && $0.bundleURL != nil && !$0.isTerminated
        }:[]
        let saving = store.batterySaver
        refreshTask = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(saving ? 930:300)) } catch { return }
            let read = Task.detached(priority:.utility) {
                let labels = badges ? WindowSystem.badges(paths):[:]
                let windows = count || extras ? WindowSystem.read(apps+other,inventoryOnly:true):[]
                let counts = count ? Dictionary(grouping:windows,by:\.pid).mapValues(\.count):[:]
                let owners = Set(other.map(\.processIdentifier))
                let visible = Set(windows.filter {
                    owners.contains($0.pid) && $0.current && $0.frame.width >= 150 && $0.frame.height >= 100
                }.map(\.pid))
                return (labels,counts,visible)
            }
            let values = await withTaskCancellationHandler { await read.value } onCancel:{ read.cancel() }
            guard let self, !Task.isCancelled else { return }
            if extras { store.includeWindows(values.2) }
            if store.appBadges != values.0 { store.appBadges = values.0 }
            if store.windowCounts != values.1 { store.windowCounts = values.1 }
            // Update badges when messages arrive without an activation.
            // Do not keep the entire switcher alive across the interval.
            self.refreshTask = Task { [weak self] in
                do { try await Task.sleep(for:.seconds(saving ? 48:12),tolerance:.seconds(saving ? 4:1)) }
                catch { return }
                self?.refreshBadges()
            }
        }
    }
    private func items(_ apps:[NSRunningApplication],screen:NSScreen,filter:pid_t? = nil,snapshot rows:[DesktopWindow]) -> WindowSelection {
        let rect = WindowSystem.display(screen)
        // Quick taps never draw icons. Resolve only the apps used by the view.
        let owners = Dictionary(apps.map { ($0.processIdentifier,$0) },uniquingKeysWith:{ first,_ in first })
        let selection = WindowSelection(prefs.filter.apply(rows,screen:rect,pid:filter),preferences:prefs,icons:[:])
        selection.loadIcon = { [weak store] pid in
            guard let app = owners[pid] else { return nil }
            return app.bundleURL.flatMap { store?.tiles.current($0.path) } ?? app.icon
        }
        selection.theme = store.popupTheme(on:screen.dockKey)
        selection.settings = { [weak self] in self?.end(); self?.store.displaySettings(.windows) }
        if !accessPaused { selection.refreshDetails(rows,in:rect,pid:filter) }
        selection.minimize = { [weak self] item,image in self?.animateMinimize(item,image:image) }
        return selection
    }
    func preview(_ app:NSRunningApplication,at index:Int,bar:DockBarState,automatic:Bool,snapshot:[DesktopWindow]? = nil) {
        guard let dock,current == nil,pending == nil,!dock.capturing,!dock.resting,!app.isTerminated,
              bar.shown,bar.layout.slots.indices.contains(index),
              let s = NSScreen.screens.first(where:{ $0.dockKey == bar.layout.screen }) else { return }
        // A hover already supplied its snapshot. A menu click needs a fresh
        // one, but must not wait for WindowServer on the AppKit thread.
        if automatic,previewRead != nil { return }
        if !automatic { cancelActivation() }
        guard let snapshot else {
            cancelPreviewRead()
            let screen = bar.layout.screen, id = bar.layout.slots[index].id
            let fetch = Task.detached(priority:.userInitiated) { WindowSystem.read([app]) }
            previewRead = Task { [weak self,weak bar] in
                let rows = await withTaskCancellationHandler { await fetch.value } onCancel:{ fetch.cancel() }
                guard !Task.isCancelled,let self else { return }
                self.previewRead = nil
                guard let bar,self.dock?.bars[screen] === bar,bar.layout.slots.indices.contains(index),
                      bar.layout.slots[index].id == id else { return }
                let slot = bar.layout.slots[index]
                guard slot.app == app || (slot.role == .more && bar.layout.overflow.contains { $0.app == app }) else { return }
                self.preview(app,at:index,bar:bar,automatic:automatic,snapshot:rows)
            }
            return
        }
        let state = items([app],screen:s,filter:app.processIdentifier,snapshot:snapshot)
        if automatic && state.nav.windows.allSatisfy({ $0.number == nil }) { state.clear(); return }
        state.dismiss = { [weak dock] in dock?.popup.hide() }
        state.choose = { [weak self,weak dock,weak state] window in
            let frame = window.minimized ? window.number.flatMap { state?.images.images[$0] }:nil
            dock?.popup.hide()
            self?.activate(window,image:frame)
        }
        let count = CGFloat(state.nav.windows.count)
        let h = state.images.enabled ? 194:58
        let size = CGSize(width:state.images.enabled ? min(662,max(300,count*204+38)):354,
                          height:count == 0 ? 161:CGFloat(94)+min(340,state.images.enabled ? CGFloat(h):count*CGFloat(h)))
        dock.present(from:bar,at:index,size:size,hover:automatic) {
            WindowPeek(state:state,app:app)
        }
        samples = state
    }
    func cancelPreviewRead() { previewRead?.cancel(); previewRead = nil }
    func clearPreview() { cancelPreviewRead(); samples?.clear(); samples = nil }

    func toggle() {
        if current != nil || pending != nil { end() }
        else { begin(direction:0,same:false,modifier:nil) }
    }

    func hotkey(direction:Int,same:Bool) {
        guard prefs.enabled else { return }
        let modifier: NSEvent.ModifierFlags = same || !prefs.command ? .option:.command
        if let current { current.acceptsRelease = true; current.nav.step(direction); return }
        if pending != nil { pending?.extra += direction; return }
        begin(direction:direction,same:same,modifier:modifier)
    }

    private func begin(direction:Int,same:Bool,modifier:NSEvent.ModifierFlags?) {
        guard let dock,!dock.capturing,!dock.resting else { return }
        cancelActivation()
        cancelPreviewRead()
        let started = ProcessInfo.processInfo.systemUptime
        dock.popup.hide(immediate:true)
        let apps = store.options.enabled && !store.running.isEmpty ? store.mostRecent:NSWorkspace.shared.runningApplications.filter {
            $0 != NSRunningApplication.current && $0.activationPolicy == .regular && !$0.isTerminated
        }
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard let screen = NSScreen.screens.first(where:{ $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        pending = WindowStart(direction:direction,started:started)
        let targets = same && pid != nil ? apps.filter { $0.processIdentifier == pid }:apps
        let fetch = Task.detached(priority:.userInitiated) { WindowSystem.read(targets) }
        reading = Task { [weak self] in
            let rows = await withTaskCancellationHandler { await fetch.value } onCancel:{ fetch.cancel() }
            guard !Task.isCancelled,let self,let request = self.pending else { return }
            self.pending = nil
            self.reading = nil
            guard let dock = self.dock,!dock.capturing,!dock.resting else { return }
            self.ready(request,apps:targets,rows:rows,screen:screen,pid:pid,same:same,modifier:modifier)
        }
    }
    private func ready(_ request:WindowStart,apps:[NSRunningApplication],rows:[DesktopWindow],screen:NSScreen,
                       pid:pid_t?,same:Bool,modifier:NSEvent.ModifierFlags?) {
        let state = items(apps,screen:screen,filter:same ? pid:nil,snapshot:rows)
        guard !state.nav.windows.isEmpty else {
            store.notify(tr("За цими фільтрами немає вікон.","No windows match these filters."))
            state.clear(); return
        }
        sourceScreen = screen
        request.apply(to:&state.nav,from:pid)
        state.dismiss = { [weak self] in self?.end() }
        state.choose = { [weak self] window in self?.end(activate:window) }
        current = state
        clearing?.cancel()
        enabledHold = modifier
        if let modifier {
            // A quick tap uses the exact same selection without flashing a panel.
            guard NSEvent.modifierFlags.contains(modifier) else { releaseModifier();return }
            pressing = Task { [weak self] in
                while !Task.isCancelled {
                    if !NSEvent.modifierFlags.contains(modifier) { self?.releaseModifier(); return }
                    do { try await Task.sleep(for:.milliseconds(18)) } catch { return }
                }
            }
            let delay = request.remaining(at:ProcessInfo.processInfo.systemUptime)
            if delay == 0 { show();return }
            opening = Task { [weak self] in
                do { try await Task.sleep(for:.seconds(delay)) } catch { return }
                guard !Task.isCancelled else { return }
                if NSEvent.modifierFlags.contains(modifier) { self?.show() }
                else { self?.releaseModifier() }
            }
        } else { show() }
    }

    private func dockFrame(_ state:WindowSelection,_ screen:NSScreen,_ size:CGSize) -> (CGRect,UnitPoint) {
        if let bar = dock?.bars[screen.dockKey] {
            bar.keyboardApp = state.nav.selection?.pid
            bar.show()
        }
        let (anchor,edge) = source(for:state.nav.selection,screen:screen)
        let tray = dock?.bars[screen.dockKey]?.layout.geometry.box
        let join = tray != nil && store.options.popover == .liquid
        let frame = DockGeometry.popover(size:size,from:anchor,edge:edge,area:store.area(screen),
                                         gap:join ? -1:7,tray:join ? tray:nil)
        let opening = DockOpening(style:join ? .liquid:.spring,edge:edge,source:anchor,frame:frame,tray:tray)
        state.tipEdge = edge
        state.tip = join ? nil:edge.vertical ? opening.origin.y:opening.origin.x
        state.opening = join ? opening:nil
        return (join ? opening.outer:frame,opening.origin)
    }
    private func follow(_ state:WindowSelection) {
        guard state === current,let screen = sourceScreen,state.preferences.presentation == .dock,panel.isVisible else { return }
        let (frame,_) = dockFrame(state,screen,state.opening?.frame.size ?? panel.frame.size)
        guard frame.origin != panel.frame.origin else { return }
        state.panelFrame = frame
        if prefs.motion == .instant || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.setFrameOrigin(frame.origin)
        } else {
            NSAnimationContext.runAnimationGroup { c in
                c.duration = 0.145
                c.timingFunction = CAMediaTimingFunction(name:.easeOut)
                panel.animator().setFrameOrigin(frame.origin)
            }
        }
    }
    private func show() {
        guard let state = current,let screen = sourceScreen else { return }
        let mode = prefs.presentation, area = screen.visibleFrame.insetBy(dx:15,dy:15)
        let size = CGSize(width:min(area.width,mode.size.width),height:min(area.height,mode.size.height))
        var frame = CGRect(x:area.midX-size.width/2,y:area.midY-size.height/2,width:size.width,height:size.height)
        var origin = UnitPoint.center
        if mode == .dock {
            (frame,origin) = dockFrame(state,screen,size)
            state.moved = { [weak self,weak state] in if let state { self?.follow(state) } }
        }
        panel.escape = { [weak self] in self?.end() }
        panel.alphaValue = 1
        panel.ignoresMouseEvents = false
        panel.becomesKeyOnlyIfNeeded = false
        state.panelFrame = frame.integral
        panel.present(WindowSwitcherView(state:state,origin:origin).id(ObjectIdentifier(state)),at:frame.integral)
        panel.makeKey()
        let click: NSEvent.EventTypeMask = [.leftMouseDown,.rightMouseDown,.otherMouseDown]
        if let token = NSEvent.addGlobalMonitorForEvents(matching:click,handler:{ [weak self] _ in self?.end() }) { tokens.append(token) }
        if let token = NSEvent.addLocalMonitorForEvents(matching:click.union([.keyDown,.flagsChanged]),handler:{ [weak self] event in
            guard let self, current != nil else { return event }
            if event.type == .flagsChanged {
                if let enabledHold, !event.modifierFlags.contains(enabledHold) { releaseModifier() }
                return event
            }
            if event.type == .keyDown { return key(event) ? nil:event }
            if event.window != panel && event.window?.parent != panel { end() }
            return event
        }) { tokens.append(token) }
    }
    private func key(_ event:NSEvent) -> Bool {
        guard let state = current else { return false }
        let style = state.preferences.presentation
        if event.modifierFlags.contains(.command),KeyCombo.letter(event.keyCode) == "M" {
            if !event.isARepeat { state.perform(.minimize) }
            return true
        }
        let action = WindowKeystroke.resolve(code:event.keyCode,key:KeyCombo.letter(event.keyCode) ?? "",
                characters:event.charactersIgnoringModifiers,list:style == .list,
                shift:event.modifierFlags.contains(.shift),repeating:event.isARepeat,count:state.nav.matches.count)
        switch action {
        case .dismiss: end()
        case .accept: commit()
        case .step(let amount): state.acceptsRelease = true; state.nav.step(amount)
        case .vertical(let direction):
            state.acceptsRelease = true
            state.nav.vertical(direction,columns:style.columns)
        case .select(let index): state.nav.select(index);commit()
        case .erase:
            if !state.nav.search.isEmpty { state.nav.search.removeLast() }
            state.acceptsRelease = true
        case .insert(let input):
            state.nav.search += input.prefix(max(0,128-state.nav.search.count))
            state.acceptsRelease = true
        case .close: state.perform(.close)
        case .quit: state.perform(.quit)
        case .minimize: state.perform(.minimize)
        case .ignore: break
        case .pass: return false
        }
        return true
    }
    private func releaseModifier() {
        guard let current else { return }
        if current.acceptsRelease && !current.processing { commit() }
        else { end() }
    }
    private func source(for item:DesktopWindow?,screen:NSScreen) -> (CGRect,DockEdge) {
        if let bar = dock?.bars[screen.dockKey] {
            let spec = bar.layout
            let index = spec.slots.firstIndex { $0.app?.processIdentifier == item?.pid && $0.app != nil }
            return (index.map(spec.geometry.anchor) ?? spec.geometry.box,spec.geometry.edge)
        }
        return (CGRect(x:screen.visibleFrame.midX-20,y:store.area(screen).minY,width:40,height:44),.bottom)
    }
    private func cancelActivation() {
        activation?.cancel()
        activation = nil
    }
    private func activate(_ w:DesktopWindow,image:NSImage?) {
        cancelActivation()
        let started = ProcessInfo.processInfo.systemUptime, token = flightEpoch
        let allowAX = !accessPaused
        activation = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let ok = await WindowSystem.perform(.raise,w,allowAX:allowAX) { target in
                guard let self, self.flightEpoch == token, target.minimized, let image,
                      ProcessInfo.processInfo.systemUptime-started < 0.7 else { return }
                self.animateMinimize(target,image:image)
            }
            guard !Task.isCancelled else { return }
            self?.activation = nil
            if !ok {
                self?.store.notify(tr("Не вдалося підняти це вікно. Перевір Універсальний доступ.","Couldn't raise that window. Check Accessibility."))
            }
        }
    }
    private func commit() { end(activate:current?.nav.selection) }

    func settingsChanged() {
        cancelActivation()
        if samples != nil { dock?.popup.hide(immediate:true); clearPreview() }
        end(immediate:true)
    }
    func stop() {
        cancelActivation()
        end(immediate:true); clearPreview(); refreshTask?.cancel()
        clearFlight()
    }
    func end(activate window: DesktopWindow? = nil,immediate:Bool = false) {
        cancelPreviewRead()
        reading?.cancel();reading = nil;pending = nil
        if immediate { clearFlight() }
        tokens.forEach(NSEvent.removeMonitor); tokens.removeAll()
        opening?.cancel(); pressing?.cancel(); clearing?.cancel()
        enabledHold = nil
        let state = current
        let frame = window?.minimized == true ? window?.number.flatMap { state?.images.images[$0] }:nil
        current = nil
        state?.moved = {}
        if let screen = sourceScreen,let bar = dock?.bars[screen.dockKey] {
            bar.keyboardApp = nil
            bar.track(NSEvent.mouseLocation)
        }
        sourceScreen = nil
        panel.ignoresMouseEvents = true
        if !immediate && panel.isVisible && prefs.motion != .instant && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let joined = state?.opening != nil && prefs.fly
            withAnimation(joined ? .linear(duration:DockRise.collapse):.easeIn(duration:0.125)) { state?.leaving = true }
            clearing = Task { [weak self] in
                do { try await Task.sleep(for:.milliseconds(joined ? 218:155)) } catch { state?.clear(); return }
                if self?.current == nil { self?.panel.clear() }
                state?.clear()
            }
        } else { panel.clear(); state?.clear() }
        if let window { activate(window,image:frame) }
    }

    private var shrinking: DockPanel?
    private var shrinkTask: Task<Void,Never>?
    private var flightEpoch = 0
    private func clearFlight() {
        flightEpoch &+= 1
        shrinkTask?.cancel();shrinkTask = nil
        shrinking?.clear();shrinking = nil
    }
    private func animateMinimize(_ item:DesktopWindow,image:NSImage?) {
        let screens = NSScreen.screens
        guard let image,prefs.minimize != .system,prefs.thumbnails,
              dock?.hub.options.behavior.animations == true,AXIsProcessTrusted(),CGPreflightScreenCaptureAccess(),
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let i = WindowFlightPlan.screen(for:item.frame,in:screens.map(WindowSystem.display)) else { return }
        let screen = screens[i]
        let (anchor,edge) = source(for:item,screen:screen)
        let target = WindowFlightPlan.target(anchor,edge:edge)
        let top = screens.first?.frame.maxY ?? screen.frame.maxY
        var from = item.frame; from.origin.y = top-item.frame.maxY
        let area = from.union(target).insetBy(dx:-12,dy:-12).intersection(screen.frame).integral
        guard WindowFlightPlan(from:from,to:target,area:area,mode:prefs.minimize,edge:edge,progress:0) != nil else { return }
        clearFlight()
        let win = DockPanel()
        win.ignoresMouseEvents = true
        win.collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary,.ignoresCycle]
        let view = ShrinkingWindow(image:image,from:from,to:target,area:area,mode:prefs.minimize,edge:edge,reverse:item.minimized)
        win.present(view,at:area)
        shrinking = win
        shrinkTask = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(485)) } catch { return }
            self?.clearFlight()
        }
    }
}

private struct ShrinkingWindow: View {
    let image:NSImage
    let from,to,area:CGRect
    let mode:WindowMinimize
    let edge:DockEdge
    let reverse:Bool
    @State private var done = false
    var body:some View {
        WindowFlight(image:image,from:from,to:to,area:area,mode:mode,edge:edge,progress:done != reverse ? 1:0)
            .onAppear { withAnimation(.timingCurve(0.3,0.08,0.31,1,duration:mode == .softGenie ? 0.445:0.355)) { done = true } }
    }
}
