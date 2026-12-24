import AppKit
import SwiftUI

/// Nonactivating panels leave the active app in place. Only a text field
/// inside a popover or the window switcher can claim keyboard focus.
final class DockPanel: NSPanel {
    private let input: Bool
    override var canBecomeKey: Bool { input }
    override var canBecomeMain: Bool { false }
    var escape: () -> Void = {}

    init(input: Bool = false, raised: Bool = false) {
        self.input = input
        super.init(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        isReleasedWhenClosed = false
        animationBehavior = .none
        isMovable = false
        acceptsMouseMovedEvents = true
        hidesOnDeactivate = false
        hasShadow = false
        level = raised ? .init(rawValue:NSWindow.Level.popUpMenu.rawValue+1) : .floating
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        becomesKeyOnlyIfNeeded = true
    }
    override func cancelOperation(_ sender: Any?) { escape() }

    func present<V: View>(_ view: V, at frame: CGRect) {
        if self.frame != frame { setFrame(frame,display:false) }
        if let content = contentView as? NSHostingView<V> {
            content.rootView = view
        } else {
            let host = NSHostingView(rootView:view)
            host.sizingOptions = []
            host.frame = .init(origin:.zero,size:frame.size)
            contentView = host
        }
        if !isVisible { orderFrontRegardless() }
    }
    func clear() {
        orderOut(nil)
        contentView = nil
        escape = {}
    }
}

struct DockOpening {
    let style: DockPopupStyle
    let edge: DockEdge
    let origin: UnitPoint
    let lift: CGFloat

    init(style: DockPopupStyle, edge: DockEdge, source: CGRect, frame: CGRect) {
        self.style = style
        self.edge = edge
        func f(_ d:CGFloat,_ span:CGFloat) -> CGFloat { min(0.95,max(0.05,d/max(1,span))) }
        let x = f(source.midX-frame.minX,frame.width), y = f(frame.maxY-source.midY,frame.height)
        switch edge {
        case .bottom: origin = UnitPoint(x:x,y:1); lift = max(0,frame.minY-source.midY)
        case .left: origin = UnitPoint(x:0,y:y); lift = max(0,frame.minX-source.midX)
        case .right: origin = UnitPoint(x:1,y:y); lift = max(0,source.midX-frame.maxX)
        }
    }
}

struct DockFlyout<Content:View>: View {
    let opening: DockOpening
    let theme: DockTheme
    let content: Content
    @State private var visible = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accessibilityReduceTransparency) private var solid
    private var motion: Animation {
        if reduce { return .easeOut(duration:0.1) }
        switch opening.style {
        case .spring: return .spring(response:0.33,dampingFraction:0.78)
        case .liquid: return .spring(response:0.42,dampingFraction:0.81)
        case .floating: return .easeOut(duration:0.22)
        }
    }
    var body: some View {
        let flat = opening.style == .floating
        let short = visible || reduce ? 1.0 : flat ? 0.965 : opening.style == .liquid ? 0.2:0.67
        let long = visible || reduce ? 1.0 : opening.style == .liquid ? 0.44:short
        let offset = visible || reduce ? 0 : (flat ? 9 : min(78,opening.lift))
        let shape = RoundedRectangle(cornerRadius:theme.pixel ? 10:23,style:.continuous)
        content
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            .background {
                ZStack {
                    if !solid { DockBlur() }
                    Color(dock:0x10111a).opacity(solid ? 1:0.86)
                    LinearGradient(colors:[theme.colors.first!.opacity(0.50),.clear,.clear],startPoint:.topLeading,endPoint:.bottomTrailing)
                }
            }.clipShape(shape)
            .overlay(shape.strokeBorder(LinearGradient(colors:[Color.white.opacity(0.32),.white.opacity(0.08),theme.frameColor.opacity(0.35)],startPoint:.topLeading,endPoint:.bottomTrailing)))
            .shadow(color:.black.opacity(0.29),radius:11,y:4)
            .preferredColorScheme(.dark).environment(\.colorScheme,.dark)
            .tint(theme.bright ? Color(dock:0xb2bfff):theme.accent)
            .padding(14)
            .scaleEffect(x:opening.edge.vertical ? short:long,y:opening.edge.vertical ? long:short,anchor:opening.origin)
            .offset(x:opening.edge == .left ? -offset:opening.edge == .right ? offset:0,y:opening.edge.vertical ? 0:offset)
            .opacity(visible ? 1:0)
            .onAppear { withAnimation(motion) { visible = true } }
    }
}

@MainActor
final class DockPopupHost {
    let panel = DockPanel(input:true, raised:true)
    private(set) var key: String?
    private(set) var display: String?
    private(set) var hover = false
    private var handlers: [Any] = []
    private var closeJob: Task<Void,Never>?
    var didClose: () -> Void = {}
    var showing: Bool { key != nil }
    var box: CGRect { panel.frame.insetBy(dx:12,dy:12) }
    var pinned = false

    @discardableResult
    func show<V:View>(_ key: String, display: String, screen: CGRect,
                      size: CGSize, source: CGRect, edge: DockEdge, theme: DockTheme,
                      style: DockPopupStyle, hover: Bool = false, @ViewBuilder content: () -> V) -> Bool {
        if self.key == key && self.display == display {
            if hover { return false }
            if !self.hover { hide(); return false }
        }
        hide(immediate:true)
        self.key = key
        self.display = display
        self.hover = hover
        let frame = DockGeometry.popover(size:size,from:source,edge:edge,area:screen,gap:13)
        let opening = DockOpening(style:style,edge:edge,source:source,frame:frame)
        panel.alphaValue = 1
        panel.escape = { [weak self] in self?.hide() }
        panel.present(DockFlyout(opening:opening,theme:theme,content:content()).id(key),
                      at:frame.insetBy(dx:-14,dy:-14))
        if !hover { panel.makeKey() }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown,.rightMouseDown,.otherMouseDown]
        if let token = NSEvent.addGlobalMonitorForEvents(matching:clicks,handler:{ [weak self] _ in
            guard let self, !pinned, NSApp.modalWindow == nil, !box.contains(NSEvent.mouseLocation) else { return }
            hide()
        }) { handlers.append(token) }
        if let token = NSEvent.addLocalMonitorForEvents(matching:clicks.union(.keyDown),handler:{ [weak self] event in
            guard let self, NSApp.modalWindow == nil else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 && (event.window == panel || NSApp.keyWindow == nil) { hide(); return nil }
            } else if !pinned, event.window !== panel, !(event.window is DockPanel),event.window?.parent !== panel {
                hide()
            }
            return event
        }) { handlers.append(token) }
        return true
    }

    func hide(immediate: Bool = false) {
        let wasOpen = showing
        closeJob?.cancel()
        key = nil; display = nil; hover = false; pinned = false
        for token in handlers { NSEvent.removeMonitor(token) }
        handlers.removeAll()
        if immediate || !panel.isVisible || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.clear()
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                panel.animator().alphaValue = 0
            }
            closeJob = Task { [weak self] in
                do { try await Task.sleep(for:.milliseconds(145)) } catch { return }
                guard let self, !showing else { return }
                panel.clear()
            }
        }
        if wasOpen { didClose() }
    }
}

struct DockPopoverTitle: View {
    let title: String
    let symbol: String
    var subtitle: String?
    var configure: (() -> Void)?
    let close: () -> Void
    var body: some View {
        HStack(spacing:10) {
            Image(systemName:symbol).font(.system(size:15,weight:.medium))
                .frame(width:33,height:33).background(.white.opacity(0.10),in:RoundedRectangle(cornerRadius:10))
            VStack(alignment:.leading,spacing:1) {
                Text(title).font(.system(size:16,weight:.semibold,design:.rounded)).lineLimit(1)
                if let subtitle { Text(subtitle).foregroundStyle(.secondary).font(.system(size:11)).lineLimit(1) }
            }
            Spacer(minLength:3)
            if let configure {
                Button(action:configure) { Image(systemName:"slider.horizontal.3").frame(width:24,height:25) }
                    .help(tr("Налаштувати", "Configure"))
            }
            Button(action:close) { Image(systemName:"xmark").font(.system(size:10,weight:.bold))
                .frame(width:24,height:24).background(.white.opacity(0.10),in:Circle()) }.help(tr("Закрити", "Close"))
        }.buttonStyle(.plain).foregroundStyle(.white)
    }
}

struct DockAction: View {
    let title: String
    let symbol: String
    var detail: String?
    var selected = false
    var color: Color = .white
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action:action) {
            HStack(spacing:10) {
                Image(systemName:symbol).symbolRenderingMode(.hierarchical).foregroundStyle(color).frame(width:24)
                Text(title).lineLimit(1)
                Spacer(minLength:4)
                if let detail { Text(detail).foregroundStyle(.secondary).lineLimit(1) }
                if selected { Image(systemName:"checkmark").fontWeight(.bold) }
            }.padding(.horizontal,9).frame(height:33).contentShape(Rectangle())
                .background(.white.opacity(over ? 0.17:selected ? 0.10:0.026),in:RoundedRectangle(cornerRadius:9))
        }.buttonStyle(.plain).onHover { over = $0 }
    }
}
