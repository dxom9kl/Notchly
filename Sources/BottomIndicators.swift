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
    var capturing = false { didSet { refresh() } }

    init(hub: Hub) { self.hub = hub }

    private var still: Bool {
        !hub.options.behavior.animations || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    func show(_ new: NotchCard, untilExit: Bool = false) {
        guard !capturing, !hub.volume.rests, new.kind.edge(in: hub.options.popups) == .bottom else { return }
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

    func dismiss() {
        clearCard()
        notice.hide()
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
        let activity = hub.bottomActivity, options = hub.options.popups
        if let card, card.kind.edge(in: options) != .bottom { dismiss() }
        guard activity.visible || card != nil else {
            hover?.cancel()
            badge.hide()
            return
        }
        guard !hub.volume.rests, !capturing, let fallback = NSScreen.notchlyDisplay else {
            dismiss()
            badge.hide()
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
            if card?.kind == .question { dismiss() }
            badge.hide()
        }
        badgeDisplay = screen.dockKey
        if followsPointer {
            if activity.questions.isEmpty { dismiss() }
            else { card = .question(activity.questions) }
        }
        func origin(_ display:NSScreen) -> CGFloat {
            let lower = display.visibleFrame.minY
            return max(lower,hub.dock.reservedFrames[display.dockKey]?.maxY ?? lower) + 14
        }
        let scale = hub.options.appearance.scale
        let still = still, hamster = hub.options.compact.liveHamster
        if activity.visible {
            let side = max(43, activity.side)
            let size = CGSize(width: 2 * side + 16, height: 36)
            let strip = Button { [weak self] in self?.activate() } label: {
                AgentStrip(activity: activity, camera: 0, side: side, moves: !still, liveHamster: hamster)
                    .frame(width: size.width, height: size.height).contentShape(Capsule())
            }.buttonStyle(.plain).onHover { [weak self] in self?.overBadge($0) }
            badge.present(strip, size: size, scale: scale, area: screen.visibleFrame, y: origin(screen),
                          interactive: true, still: still)
        } else {
            hover?.cancel()
            badge.hide()
        }
        guard let card else { return }
        let destination = target(card.kind)
        let y = activity.visible && destination.dockKey == screen.dockKey ? badge.frame.maxY+7 : origin(destination)
        let body = NotchCardView(card: card, still: still, options: options, liveHamster: hamster)
            .id(card.kind)
            .onHover { [weak self] inside in self?.overCard(inside) }
            .onTapGesture { [weak self] in
                if card.kind == .agent { self?.dismiss(); self?.openAgents() }
            }
        notice.present(body, size: card.size(options), scale: scale, area: destination.visibleFrame, y: y,
                       interactive: !card.isIndicator, still: still)
    }

    private func activate() {
        let questions = hub.bottomActivity.questions
        if questions.isEmpty { openAgents() }
        else { show(.question(questions), untilExit: true) }
    }

    private func overBadge(_ inside: Bool) {
        hover?.cancel()
        overCard(inside)
        guard inside, hub.options.behavior.hover, !hub.bottomActivity.questions.isEmpty, card?.kind != .question else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, badge.frame.contains(NSEvent.mouseLocation),
                  !hub.bottomActivity.questions.isEmpty, hub.options.behavior.hover else { return }
            activate()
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
        private var window: NSPanel?
        var frame: NSRect { window?.frame ?? .zero }

        func hide() {
            guard let window, window.contentView != nil else { return }
            window.orderOut(nil)
            window.contentView = nil
        }

        func present<V: View>(_ view: V, size: CGSize, scale: CGFloat, area: CGRect, y: CGFloat,
                              interactive: Bool, still: Bool) {
            let panel = window ?? makePanel()
            let factor = min(scale, max(1, area.width - 16) / size.width)
            let width = (size.width * factor).rounded(.up), height = (size.height * factor).rounded(.up)
            let frame = CGRect(x: (area.midX - width / 2).rounded(), y: min(y, area.maxY - height), width: width, height: height)
            let shape = RoundedRectangle(cornerRadius: min(23, size.height / 2), style: .continuous)
            let content = AnyView(view.frame(width: size.width, height: size.height)
                .foregroundStyle(.white).environment(\.colorScheme, .dark)
                .background(Color(white: 0.035), in: shape).clipShape(shape)
                .overlay(shape.strokeBorder(.white.opacity(0.16), lineWidth: 0.75).allowsHitTesting(false))
                .scaleEffect(factor).frame(width: width, height: height))
            if panel.frame != frame { panel.setFrame(frame, display: false) }
            if let host = panel.contentView as? NSHostingView<AnyView> {
                host.rootView = content
            } else {
                let host = NSHostingView(rootView: content)
                host.sizingOptions = []
                panel.contentView = host
            }
            panel.ignoresMouseEvents = !interactive
            if !panel.isVisible {
                panel.alphaValue = still ? 1 : 0
                panel.orderFrontRegardless()
                if !still {
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.14
                        panel.animator().alphaValue = 1
                    }
                }
            }
        }

        private func makePanel() -> NSPanel {
            let panel = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            panel.title = "Notchly · " + tr("Індикатори", "Indicators")
            panel.level = .init(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.isMovable = false
            panel.becomesKeyOnlyIfNeeded = true
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.animationBehavior = .none
            window = panel
            return panel
        }
    }
}
