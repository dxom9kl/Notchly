import AppKit
import SwiftUI

/// Nonactivating panels leave the active app in place. Only a text field
/// inside a popover or the window switcher can claim keyboard focus.
final class DockPanel: GlassPanel {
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
        joinDesktops()
    }
    func clear() {
        orderOut(nil)
        contentView = nil
        escape = {}
    }
}

struct DockOpening:Equatable {
    let style: DockPopupStyle
    let edge: DockEdge
    let origin: UnitPoint
    let lift: CGFloat
    let frame: CGRect
    let tray: CGRect?

    init(style: DockPopupStyle, edge: DockEdge, source: CGRect, frame: CGRect, tray: CGRect? = nil) {
        self.tray = tray
        self.frame = frame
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
    @ObservedObject var reveal:DockReveal
    var body: some View {
        let theme = reveal.theme ?? self.theme
        let corner = theme.popupCorner
        // Only the text follows the card's ink scheme. The glass follows the
        // same system appearance as the Dock, even over light wallpaper.
        let face = content.environment(\.colorScheme,theme.bright ? .light:.dark)
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        Group {
            if opening.style == .liquid {
                face
                    .modifier(DockExtrusion(opening:opening,theme:theme,reduced:reveal.reduced,closing:reveal.closing,
                                            progress:reveal.open ? 1:0))
            } else {
                face
                    .clipShape(RoundedRectangle(cornerRadius:corner,style:theme.optical ? .circular:.continuous))
                    .background { DockCardFinish(theme:theme,corner:corner,source:opening.lensSource()) }
                    .modifier(DockFlyMotion(opening:opening,reduced:reveal.reduced,corner:corner,progress:reveal.open ? 1:0))
                    .padding(14)
            }
        }
        .environment(\.dockPopupTheme,theme)
        .environment(\.locale,AppLanguage.current.locale)
        .tint(theme.bright ? Color(dock:0x4343be):theme.accent)
        .animation(reveal.reduced ? nil:.smooth(duration:0.2),value:theme)
        .onAppear { reveal.set(true) }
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
    private var reveal:DockReveal?
    var consumeEscape:(NSResponder?) -> Bool = { _ in false }
    var didOpen: () -> Void = {}
    var didClose: () -> Void = {}
    var showing: Bool { key != nil }
    private(set) var box = CGRect.zero
    var pinned = false
    var takesFiles:()->Bool = { false }

    func updateTheme(_ theme:DockTheme,on display:String) {
        guard self.display == display,let reveal,reveal.theme != theme else { return }
        reveal.theme = theme
    }

    /// A press beside the card closes it, unless it is the beginning of a drag into the card.
    private func pressedOutside() {
        guard takesFiles() else { return hide() }
        let drag = NSPasteboard(name:.drag).changeCount,open = key
        Task { [weak self] in
            while NSEvent.pressedMouseButtons & 1 != 0 { try? await Task.sleep(for:.milliseconds(70)) }
            guard let self,key == open,NSPasteboard(name:.drag).changeCount == drag else { return }
            hide()
        }
    }

    @discardableResult
    func show<V:View>(_ key: String, display: String, screen: CGRect,
                      size: CGSize, source: CGRect, edge: DockEdge, theme: DockTheme,
                      style: DockPopupStyle, hover: Bool = false, tray: CGRect? = nil, animate:Bool = true, @ViewBuilder content: () -> V) -> Bool {
        if self.key == key && self.display == display {
            if hover { return false }
            if !self.hover { hide(); return false }
        }
        // Moving between adjacent previews replaces the root in the existing
        // panel. Ordering it out between two icons flashes the desktop.
        let replaceHover = hover && self.hover && self.display == display && panel.isVisible
        dismiss(immediate:true,replacing:replaceHover)
        self.key = key
        self.display = display
        self.hover = hover
        let shape:DockPopupStyle = style == .liquid && tray == nil ? .floating:style
        var fitted = size
        if shape == .liquid {
            switch edge {
            case .bottom: fitted.height = min(size.height,max(1,screen.maxY-source.maxY-5))
            case .left: fitted.width = min(size.width,max(1,screen.maxX-source.maxX-5))
            case .right: fitted.width = min(size.width,max(1,source.minX-screen.minX-5))
            }
        }
        let frame = DockGeometry.popover(size:fitted,from:source,edge:edge,area:screen,gap:shape == .liquid ? -1:13,tray:shape == .liquid ? tray:nil)
        box = frame
        let opening = DockOpening(style:shape,edge:edge,source:source,frame:frame,tray:tray)
        panel.alphaValue = 1
        panel.escape = { [weak self] in self?.hide() }
        panel.ignoresMouseEvents = false
        let reveal = DockReveal(shape,reduced:!animate || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        self.reveal = reveal
        panel.present(DockFlyout(opening:opening,theme:theme,content:content(),reveal:reveal).id(key),
                      at:opening.outer)
        if !hover { panel.makeKey() }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown,.rightMouseDown,.otherMouseDown]
        if let token = NSEvent.addGlobalMonitorForEvents(matching:clicks,handler:{ [weak self] _ in
            guard let self, !pinned, NSApp.modalWindow == nil, !box.contains(NSEvent.mouseLocation) else { return }
            pressedOutside()
        }) { handlers.append(token) }
        if let token = NSEvent.addLocalMonitorForEvents(matching:clicks.union(.keyDown),handler:{ [weak self] event in
            guard let self, NSApp.modalWindow == nil else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 && (event.window == panel || NSApp.keyWindow == nil) {
                    if event.window == panel,consumeEscape(panel.firstResponder) { return nil }
                    hide()
                    return nil
                }
            } else if !pinned,event.window === panel {
                // The window is larger than the card. Beside the card a click closes it like everywhere else.
                if !box.insetBy(dx:-4,dy:-4).contains(NSEvent.mouseLocation) { hide() }
            } else if !pinned,!(event.window is DockPanel),event.window?.parent !== panel {
                hide()
            }
            return event
        }) { handlers.append(token) }
        didOpen()
        return true
    }

    func hide(immediate: Bool = false) {
        dismiss(immediate:immediate,replacing:false)
    }

    private func dismiss(immediate:Bool,replacing:Bool) {
        let wasOpen = showing
        if !wasOpen && !immediate { return }
        closeJob?.cancel()
        let phase = reveal
        reveal = nil
        panel.ignoresMouseEvents = true
        key = nil; display = nil; hover = false; pinned = false
        for token in handlers { NSEvent.removeMonitor(token) }
        handlers.removeAll()
        if immediate || !panel.isVisible || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            if !replacing { panel.clear() }
        } else {
            phase?.set(false)
            let ms = phase?.reduced == true ? 90:phase?.style == .liquid ? 220:157
            closeJob = Task { [weak self] in
                do { try await Task.sleep(for:.milliseconds(ms)) } catch { return }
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
    @Environment(\.dockPopupTheme) private var theme
    var body: some View {
        let glass = theme?.translucent == true && theme?.bright != true
        let badge = RoundedRectangle(cornerRadius:10,style:.continuous)
        HStack(spacing:10) {
            Image(systemName:symbol).font(.system(size:15,weight:.medium))
                .frame(width:33,height:33)
                .background(CardInk().opacity(glass ? 0.08:0.10),in:badge)
                .overlay { if glass { GlassRim(shape:badge,strength:0.32,line:0.8) } }
            VStack(alignment:.leading,spacing:1) {
                Text(title).font(.system(size:16,weight:.semibold,design:.rounded)).lineLimit(1)
                if let subtitle { Text(subtitle).foregroundStyle(.secondary).font(.system(size:11)).lineLimit(1) }
            }
            Spacer(minLength:3)
            if let configure {
                Button(action:configure) { Image(systemName:"slider.horizontal.3").frame(width:24,height:25) }
                    .help(tr("Налаштувати", "Configure"))
            }
            Button(action:close) {
                Image(systemName:"xmark").font(.system(size:10,weight:.bold))
                    .frame(width:24,height:24)
                    .background(CardInk().opacity(glass ? 0.08:0.10),in:Circle())
                    .overlay { if glass { GlassRim(shape:Circle(),strength:0.32,line:0.8) } }
            }.help(tr("Закрити", "Close"))
        }.buttonStyle(.plain).foregroundStyle(CardInk())
    }
}

struct DockAction: View {
    let title: String
    let symbol: String
    var detail: String?
    var selected = false
    var color: Color?
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action:action) {
            HStack(spacing:10) {
                Image(systemName:symbol).symbolRenderingMode(.hierarchical).foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(CardInk())).frame(width:24)
                Text(title).lineLimit(1)
                Spacer(minLength:4)
                if let detail { Text(detail).foregroundStyle(.secondary).lineLimit(1) }
                if selected { Image(systemName:"checkmark").fontWeight(.bold) }
            }.padding(.horizontal,9).frame(height:33).contentShape(Rectangle())
                .background(CardInk().opacity(over ? 0.17:selected ? 0.10:0.026),in:RoundedRectangle(cornerRadius:9))
        }.buttonStyle(.plain).onHover { over = $0 }
    }
}
