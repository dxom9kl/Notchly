import AppKit
import SwiftUI

extension NSScreen {
    /// Both edges follow one display, including after clamshell mode or a hot plug.
    static var notchlyDisplay: NSScreen? {
        screens.first { $0.safeAreaInsets.top > 0 } ?? screens.first
    }
}

/// Bottom-edge presentation shares the notch's inputs, question state and card views.
/// The badge and the card have separate hit regions. A volume HUD never eats a click.
@MainActor
final class BottomIndicators {
    private let hub: Hub
    private let badge = Surface()
    private let notice = Surface()
    private var expiry: DispatchWorkItem?
    private var hover: DispatchWorkItem?
    private var exit: DispatchWorkItem?
    private var followsPointer = false
    private var badgeDisplay:String?
    private(set) var card: NotchCard?
    var openAgents: () -> Void = {}
    var openPage: (SectionID) -> Void = { _ in }
    var hold:(Set<String>)->Void = { _ in }
    var occupied:([CGRect])->Void = { _ in }
    private var refreshing = false
    var capturing = false { didSet { refresh() } }

    init(hub: Hub) { self.hub = hub }

    private var still: Bool {
        !hub.options.behavior.animations || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    func show(_ new: NotchCard, untilExit: Bool = false) {
        guard !capturing, !hub.volume.rests, hub.quick.allows(new), new.kind.edge(in: hub.options.popups) == .bottom else { return }
        clearCard()
        card = new
        followsPointer = untilExit
        if !untilExit {
            let work = DispatchWorkItem { [weak self] in self?.dismiss() }
            expiry = work
            DispatchQueue.main.asyncAfter(deadline: .now() + new.seconds * hub.options.popups.duration.multiplier, execute: work)
        }
        refresh()
    }

    /// Adapter wattage can arrive after the plug. Update the existing scene
    /// without replaying its entrance or extending its original dismissal.
    func updatePower(_ state: PowerState?) {
        guard case .power(let current) = card else { return }
        guard let state, state.onAC else { dismiss(); return }
        guard state != current else { return }
        card = .power(state)
        refresh()
    }

    func updateSessions(_ rows: [AgentLiveSession]) {
        guard case .sessions(let agent, _) = card else { return }
        guard let next = NotchCard.projectPreview(agent, in: rows) else {
            dismiss(immediate: true)
            return
        }
        if card != next {
            card = next
            refresh()
        }
    }

    func dismiss(immediate:Bool = false) {
        let privateText = card?.kind == .question
        clearCard()
        notice.hide(immediate:immediate || privateText || hub.bottomActivity.visible)
        if !refreshing { refresh() }
    }

    private func clearCard() {
        expiry?.cancel()
        expiry = nil
        exit?.cancel()
        exit = nil
        hover?.cancel()
        hover = nil
        card = nil
        followsPointer = false
    }

    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        defer {
            occupied([badge.frame,notice.frame].filter { !$0.isEmpty })
            refreshing = false
        }
        let activity = hub.bottomActivity, options = hub.options.popups
        if let card, card.kind.edge(in: options) != .bottom { dismiss(immediate:true) }
        guard activity.visible || card != nil else {
            hover?.cancel()
            badge.hide(immediate:capturing || hub.volume.rests)
            hold([])
            return
        }
        guard !hub.volume.rests, !capturing, let fallback = NSScreen.notchlyDisplay else {
            dismiss(immediate:true)
            badge.hide(immediate:true)
            hold([])
            return
        }
        let screens = NSScreen.screens
        let connected = Set(screens.map(\.dockKey))
        func target(_ source:NotchCard.Kind) -> NSScreen {
            let id = source.display(in:options,agent:hub.dock.options.agentDisplay,
                                    connected:connected,fallback:fallback.dockKey)
            return screens.first(where:{ $0.dockKey == id }) ?? fallback
        }
        let screen = target(.agent)
        if let badgeDisplay,badgeDisplay != screen.dockKey {
            hover?.cancel()
            // A disconnected or newly assigned monitor may be a projector.
            // Move the question mark, never an open question's contents.
            if card?.kind == .question { dismiss(immediate:true) }
            badge.hide(immediate:true)
        }
        badgeDisplay = screen.dockKey
        if case .sessions(let agent, _) = card,
           !hub.options.agents.showsOrigins || (agent == .codex ? activity.codex.count : activity.claude.count) == 0 {
            dismiss(immediate: true)
        }
        if case .question(let shown) = card {
            let pending = activity.pending(shown,showText:hub.canPreviewQuestions)
            if pending.isEmpty { dismiss(immediate:true) }
            else { card = .question(pending) }
        }
        let destination = card.map { target($0.kind) }
        var requests = Set<String>()
        if options.revealDock {
            if activity.visible { requests.insert(screen.dockKey) }
            if let destination { requests.insert(destination.dockKey) }
        }
        hold(requests)
        func layout(_ display:NSScreen,_ size:CGSize) -> DockIndicatorLayout {
            let key = display.dockKey
            return DockIndicatorLayout(size:size,area:hub.dock.area(display),tray:hub.dock.reservedFrames[key],
                       scale:hub.options.appearance.scale,style:hub.dock.options.popover,
                       theme:hub.dock.reservedThemes[key] ?? hub.dock.popupTheme(on:key),alignment:options.bottomAlignment)
        }
        let still = still, hamster = hub.options.compact.liveHamster
        // One connected surface at a time on each screen. A short HUD can
        // temporarily replace the badge without resetting the agent session.
        if activity.visible && destination?.dockKey != screen.dockKey {
            let strip = DockAgentIndicator(activity:activity,moves:!still,hamster:hamster)
            let body = Button { [weak self] in self?.activate() } label: {
                strip.contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { [weak self] in self?.overBadge($0) }
            badge.present(body,layout:layout(screen,strip.size),interactive:true,still:still)
        } else {
            hover?.cancel()
            badge.hide(immediate:destination != nil)
        }
        guard let card,let destination else { return }
        let indicator = DockIndicator(card:card,options:options,still:still,hamster:hamster)
        let body = indicator.id(card.kind)
            .onHover { [weak self] inside in self?.overCard(inside) }
            .onTapGesture { [weak self] in
                guard card.kind != .question,let page = card.cardPage else { return }
                self?.dismiss()
                if page == .agents { self?.openAgents() }
                else { self?.openPage(page) }
            }
        notice.present(body,layout:layout(destination,indicator.size),interactive:!card.isIndicator,still:still)
    }

    private func activate(hovering: Bool = false) {
        let handled = AgentNavigator.interact(hub.bottomActivity, left: NSEvent.mouseLocation.x < badge.frame.midX,
                                              hover: hovering, options: hub.options.agents) {
            show($0, untilExit: true)
        }
        if !handled && !hovering { openAgents() }
    }

    private func overBadge(_ inside: Bool) {
        hover?.cancel()
        overCard(inside)
        guard inside, hub.options.behavior.hover, card?.kind != .question,
              hub.options.agents.showsOrigins || !hub.bottomActivity.questions.isEmpty else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, badge.frame.contains(NSEvent.mouseLocation), hub.options.behavior.hover else { return }
            activate(hovering: true)
        }
        hover = work
        DispatchQueue.main.asyncAfter(deadline: .now() + hub.options.behavior.openMS / 1000, execute: work)
    }

    private func overCard(_ inside: Bool) {
        exit?.cancel()
        guard !inside, followsPointer else { return }
        // Allow crossing the small gap from the question mark to the buttons.
        let work = DispatchWorkItem { [weak self] in
            guard let self, followsPointer, !badge.frame.contains(NSEvent.mouseLocation),
                  !notice.frame.contains(NSEvent.mouseLocation) else { return }
            dismiss()
        }
        exit = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    /// Allocate windows only when this edge is actually used. Discard hidden view
    /// trees so no agent animation or question preview lives on after dismissal.
    @MainActor
    private final class Surface {
        private var window:NSPanel?
        private var reveal:DockReveal?
        private var clearing:Task<Void,Never>?
        private var pointers = [Any]()
        private(set) var frame = NSRect.zero

        func hide(immediate:Bool = false) {
            pointers.forEach(NSEvent.removeMonitor)
            pointers.removeAll()
            frame = .zero
            guard let window,window.contentView != nil else { return }
            window.ignoresMouseEvents = true
            if immediate || reveal == nil {
                clearing?.cancel();clearing = nil
                window.orderOut(nil)
                window.contentView = nil
                reveal = nil
                return
            }
            guard clearing == nil else { return }
            reveal?.set(false)
            let delay = reveal?.reduced == true ? 90:reveal?.style == .liquid ? 220:157
            clearing = Task { [weak self] in
                do { try await Task.sleep(for:.milliseconds(delay)) } catch { return }
                self?.hide(immediate:true)
            }
        }
        private func pointer() {
            guard let window else { return }
            let inside = frame.insetBy(dx:-1,dy:-1).contains(NSEvent.mouseLocation)
            if window.ignoresMouseEvents == inside { window.ignoresMouseEvents = !inside }
        }
        func present<V:View>(_ view:V,layout:DockIndicatorLayout,interactive:Bool,still:Bool) {
            clearing?.cancel();clearing = nil
            let panel = window ?? makePanel()
            let opening = layout.opening
            let display = opening.outer
            frame = opening.frame
            let phase:DockReveal
            if let reveal,reveal.style == opening.style,reveal.reduced == still {
                phase = reveal
            } else {
                phase = DockReveal(opening.style,reduced:still)
                reveal = phase
            }
            let size = opening.frame.size
            let content = view.scaleEffect(layout.factor)
                .frame(width:size.width,height:size.height)
            let body = AnyView(DockFlyout(opening:opening,theme:layout.theme,content:content,reveal:phase))
            if panel.frame != display { panel.setFrame(display,display:false) }
            if let host = panel.contentView as? NSHostingView<AnyView> {
                host.rootView = body
            } else {
                let host = NSHostingView(rootView:body)
                host.sizingOptions = []
                host.frame = CGRect(origin:.zero,size:display.size)
                panel.contentView = host
            }
            if interactive {
                if pointers.isEmpty {
                    if let token = NSEvent.addLocalMonitorForEvents(matching:.mouseMoved,handler:{ [weak self] event in
                        self?.pointer()
                        return event
                    }) { pointers.append(token) }
                    if let token = NSEvent.addGlobalMonitorForEvents(matching:.mouseMoved,handler:{ [weak self] _ in
                        self?.pointer()
                    }) { pointers.append(token) }
                }
                pointer()
            } else {
                pointers.forEach(NSEvent.removeMonitor)
                pointers.removeAll()
                panel.ignoresMouseEvents = true
            }
            if !panel.isVisible { panel.orderFrontRegardless() }
            panel.joinDesktops()
            // Switching between live cards can reuse the NSHostingView, in
            // which case onAppear is not delivered a second time.
            if !phase.open {
                Task { @MainActor [weak self,weak phase] in
                    guard let self,let phase,self.reveal === phase,clearing == nil else { return }
                    phase.set(true)
                }
            }
        }

        private func makePanel() -> NSPanel {
            let panel = GlassPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            panel.title = "Notchly · " + tr("Індикатори", "Indicators")
            panel.level = .init(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.isMovable = false
            panel.becomesKeyOnlyIfNeeded = true
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.acceptsMouseMovedEvents = true
            panel.sharingType = .none
            panel.hasShadow = false
            panel.animationBehavior = .none
            window = panel
            return panel
        }
    }
}
