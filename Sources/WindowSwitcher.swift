import AppKit
import SwiftUI
import Combine

@MainActor
final class WindowSelection: ObservableObject {
    @Published var nav: WindowNavigator {
        didSet { if oldValue.selection?.pid != nav.selection?.pid { moved() } }
    }
    @Published var opening:DockOpening?
    @Published var tip:CGFloat?
    @Published var tipEdge = DockEdge.bottom
    @Published var leaving = false
    var theme = DockTheme.glass
    var moved: () -> Void = {}
    @Published var hint: String?
    let preferences: WindowPreferences
    let images: WindowImages
    let icons: [pid_t:NSImage]
    var choose: (DesktopWindow) -> Void = { _ in }
    var dismiss: () -> Void = {}
    var settings: () -> Void = {}
    var minimize: (DesktopWindow,NSImage?) -> Void = { _,_ in }
    private var processing = false
    private var details: Task<Void,Never>?
    init(_ items:[DesktopWindow],preferences:WindowPreferences,icons:[pid_t:NSImage]) {
        self.preferences = preferences
        self.icons = icons
        images = WindowImages(preferences.thumbnails)
        nav = WindowNavigator(windows:items)
    }
    func refreshDetails(_ rows:[DesktopWindow],in screen:CGRect,pid:pid_t?) {
        guard AXIsProcessTrusted() else { return }
        details?.cancel()
        let priority = Task.detached(priority:.userInitiated) { WindowSystem.updated(rows) }
        details = Task { [weak self] in
            let next = await withTaskCancellationHandler { await priority.value } onCancel:{ priority.cancel() }
            guard let self,!Task.isCancelled,!processing else { return }
            let selected = nav.selection?.id
            let currentIDs = Set(nav.windows.map(\.id))
            let initially = Set(preferences.filter.apply(rows,screen:screen,pid:pid).map(\.id))
            let dismissed = initially.subtracting(currentIDs)
            nav.windows = preferences.filter.apply(next,screen:screen,pid:pid).filter { !dismissed.contains($0.id) }
            let kept = nav.matches
            nav.select(kept.firstIndex { $0.id == selected } ?? max(0,min(nav.position,kept.count-1)))
        }
    }
    func clear() {
        details?.cancel(); details = nil
        images.clear()
    }
    func perform(_ command:WindowSystem.Operation, _ window:DesktopWindow? = nil) {
        guard !processing, let item = window ?? nav.selection else { return }
        if command == .raise { choose(item); return }
        if command != .quit && !AXIsProcessTrusted() {
            hint = tr("Ця дія потребує Універсального доступу.","This action needs Accessibility access.")
            return
        }
        processing = true
        let snapshot = item.number.flatMap { images.images[$0] }
        Task {
            let ok = await WindowSystem.perform(command,item)
            processing = false
            guard ok else {
                hint = tr("Не вдалося визначити доступне вікно.","Couldn't identify an available window.")
                return
            }
            if command == .minimize && !item.minimized { minimize(item,snapshot) }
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
    private var tokens = [Any]()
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
    private var startPoint = CGPoint.zero
    private var trusted = false
    let store: DockStore

    init(_ store:DockStore) { self.store = store }
    private var prefs: WindowPreferences { WindowPreferences(store.options.preferences) }

    func bind(_ dock:DockController) {
        self.dock = dock
        store.toggleWindows = { [weak self] in self?.toggle() }
        store.refreshWindows = { [weak self] in self?.refreshBadges() }
        dock.applicationWindows = { [weak self] bar,i,app,automatic in self?.preview(app,at:i,bar:bar,automatic:automatic) }
    }
    func refreshBadges() {
        refreshTask?.cancel()
        guard barShowing,store.options.enabled else { return }
        let badges = store.options.showBadges && AXIsProcessTrusted()
        let count = store.options.wantsWindowCount
        let extras = store.options.showRunning && store.options.flag("accessories")
        if !badges && !store.appBadges.isEmpty { store.appBadges = [:] }
        if !count && !store.windowCounts.isEmpty { store.windowCounts = [:] }
        if !extras { store.includeWindows([]) }
        guard badges || count || extras else { return }
        let apps = store.running
        let paths = Dictionary(apps.compactMap { app in app.bundleURL.map { ($0.path,app.processIdentifier) } },uniquingKeysWith:{ a,_ in a })
        let other = extras ? NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .accessory && $0 != NSRunningApplication.current && $0.bundleURL != nil && !$0.isTerminated
        }:[]
        let saving = store.batterySaver
        refreshTask = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(saving ? 930:300)) } catch { return }
            let values = await Task.detached(priority:.utility) {
                let labels = badges ? WindowSystem.badges(paths):[:]
                let windows = count || extras ? WindowSystem.read(apps+other).filter { $0.number != nil }:[]
                let counts = count ? Dictionary(grouping:windows,by:\.pid).mapValues(\.count):[:]
                let owners = Set(other.map(\.processIdentifier))
                let visible = Set(windows.filter {
                    owners.contains($0.pid) && $0.current && $0.frame.width >= 150 && $0.frame.height >= 100
                }.map(\.pid))
                return (labels,counts,visible)
            }.value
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
    private func items(_ apps:[NSRunningApplication],screen:NSScreen,filter:pid_t? = nil) -> WindowSelection {
        let rows = WindowSystem.read(apps), rect = WindowSystem.display(screen)
        let icons = Dictionary(apps.compactMap { app in app.icon.map { (app.processIdentifier,$0) } },uniquingKeysWith:{ first,_ in first })
        let selection = WindowSelection(prefs.filter.apply(rows,screen:rect,pid:filter),preferences:prefs,icons:icons)
        selection.theme = store.options.profile(on:screen.dockKey).theme
        selection.settings = { [weak self] in self?.end(); self?.store.displaySettings(.windows) }
        selection.refreshDetails(rows,in:rect,pid:filter)
        selection.minimize = { [weak self] item,image in self?.animateMinimize(item,image:image) }
        return selection
    }
    func preview(_ app:NSRunningApplication,at index:Int,bar:DockBarState,automatic:Bool) {
        guard let dock,current == nil,let s = NSScreen.screens.first(where:{ $0.dockKey == bar.layout.screen }) else { return }
        let state = items([app],screen:s,filter:app.processIdentifier)
        if automatic && state.nav.windows.allSatisfy({ $0.number == nil }) { state.clear(); return }
        state.dismiss = { [weak dock] in dock?.popup.hide() }
        state.choose = { [weak self,weak dock] window in
            dock?.popup.hide()
            self?.activate(window)
        }
        let count = CGFloat(state.nav.windows.count)
        let h = prefs.thumbnails ? 194:58
        let size = CGSize(width:prefs.thumbnails ? min(662,max(300,count*204+38)):354,
                          height:count == 0 ? 161:CGFloat(94)+min(340,prefs.thumbnails ? CGFloat(h):count*CGFloat(h)))
        dock.present(from:bar,at:index,size:size,hover:automatic) {
            WindowPeek(state:state,app:app)
        }
        samples = state
    }
    func clearPreview() { samples?.clear(); samples = nil }

    func toggle() {
        if current != nil { end() }
        else { begin(direction:0,same:false,modifier:nil) }
    }

    func hotkey(direction:Int,same:Bool) {
        guard prefs.enabled else { return }
        let modifier: NSEvent.ModifierFlags = same || !prefs.command ? .option:.command
        if let current { current.nav.step(direction); return }
        begin(direction:direction,same:same,modifier:modifier)
    }

    private func begin(direction:Int,same:Bool,modifier:NSEvent.ModifierFlags?) {
        guard let dock,!dock.capturing,!dock.resting else { return }
        dock.popup.hide(immediate:true)
        let apps = store.options.enabled && !store.running.isEmpty ? store.mostRecent:NSWorkspace.shared.runningApplications.filter {
            $0 != NSRunningApplication.current && $0.activationPolicy == .regular && !$0.isTerminated
        }
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard let screen = NSScreen.screens.first(where:{ $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        sourceScreen = screen
        let state = items(apps,screen:screen,filter:same ? pid:nil)
        guard !state.nav.windows.isEmpty else {
            store.notify(tr("За цими фільтрами немає вікон.","No windows match these filters."))
            state.clear(); return
        }
        if let index = state.nav.windows.firstIndex(where:{ $0.pid == pid }) {
            state.nav.select(index)
            state.nav.step(direction)
        }
        state.dismiss = { [weak self] in self?.end() }
        state.choose = { [weak self] window in self?.end(activate:window) }
        current = state
        clearing?.cancel()
        enabledHold = modifier
        if let modifier {
            // A quick tap uses the exact same selection without flashing a panel.
            pressing = Task { [weak self] in
                while !Task.isCancelled {
                    if !NSEvent.modifierFlags.contains(modifier) { self?.commit(); return }
                    do { try await Task.sleep(for:.milliseconds(18)) } catch { return }
                }
            }
            opening = Task { [weak self] in
                do { try await Task.sleep(for:.milliseconds(105)) } catch { return }
                self?.show()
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
        let frame = DockGeometry.popover(size:size,from:anchor,edge:edge,area:screen.visibleFrame,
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
        startPoint = NSEvent.mouseLocation
        trusted = AXIsProcessTrusted()
        panel.escape = { [weak self] in self?.end() }
        panel.alphaValue = 1
        panel.ignoresMouseEvents = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.present(WindowSwitcherView(state:state,origin:origin).id(ObjectIdentifier(state)),at:frame.integral)
        panel.makeKey()
        let click: NSEvent.EventTypeMask = [.leftMouseDown,.rightMouseDown,.otherMouseDown]
        if let token = NSEvent.addGlobalMonitorForEvents(matching:click,handler:{ [weak self] _ in self?.end() }) { tokens.append(token) }
        if let token = NSEvent.addLocalMonitorForEvents(matching:click.union([.keyDown,.flagsChanged]),handler:{ [weak self] event in
            guard let self, current != nil else { return event }
            if event.type == .flagsChanged {
                if let enabledHold, !event.modifierFlags.contains(enabledHold) { commit() }
                return event
            }
            if event.type == .keyDown { return key(event) ? nil:event }
            if event.window != panel && event.window?.parent != panel { end() }
            return event
        }) { tokens.append(token) }
    }
    private func key(_ event:NSEvent) -> Bool {
        guard let state = current else { return false }
        let style = prefs.presentation
        switch event.keyCode {
        case 53: end()
        case 36,76: commit()
        case 123: state.nav.step(-1)
        case 124: state.nav.step(1)
        case 125: state.nav.step(style.columns)
        case 126: state.nav.step(-style.columns)
        case 48: state.nav.step(event.modifierFlags.contains(.shift) ? -1:1)
        case 51 where style == .list: if !state.nav.search.isEmpty { state.nav.search.removeLast() }
        default:
            let key = KeyCombo.letter(event.keyCode) ?? ""
            let shift = event.modifierFlags.contains(.shift)
            if style == .list, let number = Int(key), number > 0, state.nav.matches.indices.contains(number-1) {
                state.nav.select(number-1); commit()
            } else if ["W","Q","M"].contains(key) && (style != .list || shift) {
                if !event.isARepeat { state.perform(key == "W" ? .close:key == "Q" ? .quit:.minimize) }
            } else if style == .list,let chars = event.charactersIgnoringModifiers,!chars.isEmpty,
                      !chars.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || $0.value >= 0xf700 }) {
                state.nav.search += chars
            } else { return false }
        }
        return true
    }
    private func source(for item:DesktopWindow?,screen:NSScreen) -> (CGRect,DockEdge) {
        if let bar = dock?.bars[screen.dockKey] {
            let spec = bar.layout
            let index = spec.slots.firstIndex { $0.app?.processIdentifier == item?.pid && $0.app != nil }
            return (index.map(spec.geometry.anchor) ?? spec.geometry.box,spec.geometry.edge)
        }
        return (CGRect(x:screen.visibleFrame.midX-20,y:screen.visibleFrame.minY,width:40,height:44),.bottom)
    }
    private func activate(_ w:DesktopWindow) {
        Task { [weak self] in
            if !(await WindowSystem.perform(.raise,w)) {
                self?.store.notify(tr("Не вдалося підняти це вікно. Перевір Універсальний доступ.","Couldn't raise that window. Check Accessibility."))
            }
        }
    }
    private func commit() { end(activate:current?.nav.selection) }

    func stop() {
        end(immediate:true); clearPreview(); refreshTask?.cancel()
        shrinkTask?.cancel();shrinking?.clear();shrinking = nil
    }
    func end(activate window: DesktopWindow? = nil,immediate:Bool = false) {
        tokens.forEach(NSEvent.removeMonitor); tokens.removeAll()
        opening?.cancel(); pressing?.cancel(); clearing?.cancel()
        enabledHold = nil
        let state = current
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
        if let window { activate(window) }
    }

    private var shrinking: DockPanel?
    private var shrinkTask: Task<Void,Never>?
    private func animateMinimize(_ item:DesktopWindow,image:NSImage?) {
        guard let image,prefs.minimize != .system,!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let screen = NSScreen.screens.first(where:{ WindowSystem.display($0).intersects(item.frame) }) else { return }
        let (target,edge) = source(for:item,screen:screen)
        let top = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        var from = item.frame; from.origin.y = top-item.frame.maxY
        let area = screen.frame
        shrinkTask?.cancel()
        shrinking?.clear()
        let win = DockPanel()
        win.ignoresMouseEvents = true
        let view = ShrinkingWindow(image:image,from:from,to:target,area:area,mode:prefs.minimize,edge:edge)
        win.present(view,at:area)
        shrinking = win
        shrinkTask = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(485)) } catch { return }
            self?.shrinking?.clear(); self?.shrinking = nil
        }
    }
}

private struct ShrinkingWindow: View {
    let image:NSImage
    let from,to,area:CGRect
    let mode:WindowMinimize
    let edge:DockEdge
    @State private var done = false
    var body:some View {
        WindowFlight(image:image,from:from,to:to,area:area,mode:mode,edge:edge,progress:done ? 1:0)
            .onAppear { withAnimation(.timingCurve(0.3,0.08,0.31,1,duration:mode == .softGenie ? 0.445:0.355)) { done = true } }
    }
}

/// The preview image bends into the destination a strip at a time. Its original
/// window is never covered or resized by the animation if the AX request fails.
struct WindowFlight:View,Animatable {
    let image:NSImage
    let from,to,area:CGRect
    let mode:WindowMinimize
    let edge:DockEdge
    var progress:CGFloat
    var animatableData:CGFloat { get { progress } set { progress = newValue } }
    var body:some View {
        Canvas { graphics,_ in
            let p = min(1,max(0,progress)),v = edge.vertical
            let src = CGRect(x:from.minX-area.minX,y:area.maxY-from.maxY,width:from.width,height:from.height)
            let end = CGRect(x:to.minX-area.minX,y:area.maxY-to.maxY,width:to.width,height:to.height)
            let img = graphics.resolve(Image(nsImage:image))
            let n = mode == .scale || mode == .system ? 1:64
            let length = (v ? src.width:src.height)*(1-p)+(v ? end.width:end.height)*p
            let start = (v ? src.minX:src.minY)*(1-p)+(v ? end.minX:end.minY)*p
            let step = length/CGFloat(n)
            graphics.opacity = min(1,(1-p)*4)
            for i in 0..<n {
                let along = (CGFloat(i)+0.5)/CGFloat(n)
                let leading = edge == .left ? 1-along:along
                let bias:CGFloat = mode == .funnel ? leading*1.3:mode == .genie ? (leading-0.19)*1.07:mode == .softGenie ? (leading-0.45)*0.62:0
                let t = max(0,min(1,p+bias*sin(p * .pi)*0.63))
                let narrowed = mode == .funnel ? t:t*t*(3-2*t)
                let w = max(1,(v ? src.height:src.width)*(1-narrowed)+(v ? end.height:end.width)*narrowed)
                let center = (v ? src.midY:src.midX)*(1-t)+(v ? end.midY:end.midX)*t
                let extent = center-w/2
                let f = v ? CGRect(x:start,y:extent,width:length,height:w):CGRect(x:extent,y:start,width:w,height:length)
                let d = start+step*CGFloat(i)
                let clip = v ? CGRect(x:d,y:extent,width:step+0.75,height:w):CGRect(x:extent,y:d,width:w,height:step+0.75)
                var strip = graphics
                strip.clip(to:Path(clip))
                strip.draw(img,in:f)
            }
        }.allowsHitTesting(false)
    }
}
