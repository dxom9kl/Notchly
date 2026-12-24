import AppKit
import SwiftUI
import Combine

@MainActor
final class WindowSelection: ObservableObject {
    @Published var nav: WindowNavigator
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
        if command == .minimize && !item.minimized { minimize(item,item.number.flatMap { images.images[$0] }) }
        Task {
            let ok = await WindowSystem.perform(command,item)
            processing = false
            guard ok else {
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
    private var tokens = [Any]()
    private var pressing: Task<Void,Never>?
    private var opening: Task<Void,Never>?
    private var clearing: Task<Void,Never>?
    private var refreshTask: Task<Void,Never>?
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
        guard store.options.enabled,store.options.showBadges || store.options.marker == .windows else { return }
        let apps = store.running
        let paths = Dictionary(apps.compactMap { app in app.bundleURL.map { ($0.path,app.processIdentifier) } },uniquingKeysWith:{ a,_ in a })
        let count = store.options.marker == .windows
        let badges = store.options.showBadges
        refreshTask = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(250)) } catch { return }
            let values = await Task.detached(priority:.utility) {
                let labels = badges ? WindowSystem.badges(paths):[:]
                let counts = count ? Dictionary(grouping:WindowSystem.read(apps).filter { $0.number != nil },by:\.pid).mapValues(\.count):[:]
                return (labels,counts)
            }.value
            guard let self, !Task.isCancelled else { return }
            if store.appBadges != values.0 { store.appBadges = values.0 }
            if store.windowCounts != values.1 { store.windowCounts = values.1 }
        }
    }
    private func items(_ apps:[NSRunningApplication],screen:NSScreen,filter:pid_t? = nil) -> WindowSelection {
        let rows = WindowSystem.read(apps), rect = WindowSystem.display(screen)
        let icons = Dictionary(apps.compactMap { app in app.icon.map { (app.processIdentifier,$0) } },uniquingKeysWith:{ first,_ in first })
        let selection = WindowSelection(prefs.filter.apply(rows,screen:rect,pid:filter),preferences:prefs,icons:icons)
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

    private func show() {
        guard let state = current,let screen = sourceScreen else { return }
        let mode = prefs.presentation, area = screen.visibleFrame.insetBy(dx:15,dy:15)
        let size = CGSize(width:min(area.width,mode.size.width),height:min(area.height,mode.size.height))
        var frame = CGRect(x:area.midX-size.width/2,y:area.midY-size.height/2,width:size.width,height:size.height)
        var origin = UnitPoint.center
        if mode == .dock {
            let (anchor,edge) = source(for:state.nav.selection,screen:screen)
            frame = DockGeometry.popover(size:size,from:anchor,edge:edge,area:area)
            origin = DockOpening(style:.spring,edge:edge,source:anchor,frame:frame).origin
        }
        startPoint = NSEvent.mouseLocation
        trusted = AXIsProcessTrusted()
        panel.escape = { [weak self] in self?.end() }
        panel.alphaValue = 1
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
    }
    func end(activate window: DesktopWindow? = nil,immediate:Bool = false) {
        tokens.forEach(NSEvent.removeMonitor); tokens.removeAll()
        opening?.cancel(); pressing?.cancel(); clearing?.cancel()
        enabledHold = nil
        let state = current
        current = nil
        let screen = sourceScreen
        sourceScreen = nil
        if !immediate && panel.isVisible && prefs.motion != .instant && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.125
                panel.animator().alphaValue = 0
                if prefs.fly,let screen,let window {
                    let box = source(for:window,screen:screen).0
                    let from = panel.frame
                    let origin = NSPoint(x:from.minX+(box.midX-from.midX)*0.18,y:from.minY+(box.midY-from.midY)*0.18)
                    panel.animator().setFrameOrigin(origin)
                }
            }
            clearing = Task { [weak self] in
                do { try await Task.sleep(for:.milliseconds(155)) } catch { state?.clear(); return }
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
        let target = source(for:item,screen:screen).0, top = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        var from = item.frame; from.origin.y = top-item.frame.maxY
        let area = screen.frame
        shrinkTask?.cancel()
        shrinking?.clear()
        let win = DockPanel()
        win.ignoresMouseEvents = true
        let view = ShrinkingWindow(image:image,from:from,to:target,area:area,mode:prefs.minimize)
        win.present(view,at:area)
        shrinking = win
        shrinkTask = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(400)) } catch { return }
            self?.shrinking?.clear(); self?.shrinking = nil
        }
    }
}

private struct ShrinkingWindow: View {
    let image: NSImage
    let from,to,area: CGRect
    let mode: WindowMinimize
    @State private var done = false
    var body: some View {
        let frame = done ? to:from
        Image(nsImage:image).resizable()
            .frame(width:max(1,frame.width),height:max(1,frame.height))
            .clipShape(RoundedRectangle(cornerRadius:12))
            .scaleEffect(x:done && mode == .funnel ? 0.15:1,y:done && mode == .genie ? 1.45:1)
            .rotation3DEffect(.degrees(done && mode == .genie ? -72:0),axis:(1,0,0),anchor:.bottom)
            .position(x:frame.midX-area.minX,y:area.maxY-frame.midY)
            .blur(radius:mode == .dissolve && done ? 8:0)
            .opacity(done ? 0:0.9)
            .onAppear { withAnimation(.timingCurve(0.32,0.04,0.21,1,duration:0.36)) { done = true } }
    }
}
