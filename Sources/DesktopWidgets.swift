import AppKit
import Combine
import SwiftUI

/// Pinned widgets share the Dock's entries and services. Windows only own
/// the presentation, never timers, network tasks or power observers.
@MainActor
final class DesktopWidgets: ObservableObject {
    static let shared = DesktopWidgets()
    private static let storage = "dock.desktop.pins"
    private static let visibility = "dock.desktop.hidden"
    fileprivate weak var owner: DockController?
    private var windows: [UUID: DesktopWidgetWindow] = [:]
    @Published private(set) var pins: [DesktopPin]
    @Published var hidden: Bool {
        didSet {
            guard oldValue != hidden else { return }
            defaults.set(hidden, forKey: Self.visibility)
            changed()
        }
    }
    @Published var presentationHidden = false {
        didSet { if oldValue != presentationHidden { changed() } }
    }
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        pins = DesktopPin.restored(defaults.data(forKey: Self.storage))
        hidden = defaults.bool(forKey: Self.visibility)
    }

    var entries: [DockEntry] {
        guard !windows.isEmpty else { return [] }
        let popup = owner?.popup.key
        return pins.compactMap { pin in
            guard let window = windows[pin.id], !window.covered || popup == key(pin.id) else { return nil }
            return pin.entry
        }
    }
    var ownsPopup: Bool { owner?.popup.key?.hasPrefix("desktop-") == true }

    func start(_ owner: DockController) { self.owner = owner }
    func shutdown() {
        if ownsPopup { owner?.popup.hide(immediate: true) }
        windows.values.forEach { $0.dismiss() }
        windows.removeAll()
        owner = nil
    }

    func pin(_ entry: DockEntry, profile: DockProfile) {
        guard entry.kind == .widget, entry.valid else { return }
        if let existing = pins.first(where: { $0.entry.id == entry.id }) {
            reveal(existing.id)
            return
        }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        var pin = DesktopPin(entry: entry, profile: profile.id, display: screen.dockKey)
        pin.arrange(in: screen.visibleFrame, avoiding: windows.values.map(\.frame))
        pins.append(pin)
        changed(save: true)
        reveal(pin.id)
    }

    func remove(_ id: UUID) {
        guard let i = pins.firstIndex(where: { $0.id == id }) else { return }
        pins.remove(at: i)
        changed(save: true)
    }

    func reveal(_ id: UUID) {
        guard !presentationHidden, pins.contains(where: { $0.id == id }) else { return }
        if hidden { hidden = false }
        windows[id]?.flash()
    }

    func resize(_ id: UUID, scale: Double) {
        guard let i = pins.firstIndex(where: { $0.id == id }) else { return }
        pins[i].scale = DesktopPin.clamped(scale)
        changed(save: true)
    }

    /// Widget panels normally edit through the owning Dock profile. When
    /// there is no Dock copy the same controls update the pinned entry.
    func edit(_ id: UUID, profile: UUID?, in store: DockStore, _ mutate: (inout DockEntry) -> Void) {
        guard owner?.store === store,
              let i = pins.firstIndex(where: { $0.entry.id == id && (profile == nil || $0.profile == profile) }) else { return }
        var entry = pins[i].entry
        mutate(&entry)
        guard entry != pins[i].entry, entry.kind == .widget, entry.valid else { return }
        pins[i].entry = entry
        changed(save: true)
    }

    private func savePins() {
        if let data = try? JSONEncoder().encode(pins) { defaults.set(data, forKey: Self.storage) }
    }

    private func changed(save: Bool = false) {
        if save { savePins() }
        refresh()
        owner?.desktopSourcesChanged()
    }

    /// Screen changes are fed by DockController. Temporarily moving a pin
    /// to the primary screen never overwrites its preferred display.
    func refresh() {
        guard let owner, !pins.isEmpty || !windows.isEmpty else { return }
        let options = owner.store.options
        var next = pins
        for i in next.indices {
            let pin = next[i]
            if let profile = options.profiles.first(where: { $0.id == pin.profile }) {
                if let entry = profile.items.first(where: { $0.id == pin.entry.id && $0.kind == .widget }) {
                    next[i].entry = entry
                }
            } else {
                next[i].profile = options.active.id
            }
        }
        if next != pins { pins = next; savePins() }
        let screens = NSScreen.screens
        let showing = !hidden && !presentationHidden && !owner.resting && !screens.isEmpty
        let ids = showing ? Set(pins.map(\.id)) : []
        for id in Set(windows.keys).subtracting(ids) {
            if owner.popup.key == key(id) { owner.popup.hide(immediate: true) }
            windows.removeValue(forKey: id)?.dismiss()
        }
        guard showing, !pins.isEmpty, let first = screens.first else { return }
        let displays = Dictionary(screens.map { ($0.dockKey, $0) }, uniquingKeysWith: { a, _ in a })
        let connected = pins.filter { displays[$0.display] != nil }
        let other = pins.filter { displays[$0.display] == nil }
        var occupied: [CGRect] = []
        for var pin in connected + other {
            let screen = displays[pin.display] ?? first
            if displays[pin.display] == nil {
                pin.arrange(in: screen.visibleFrame, avoiding: occupied)
            }
            let frame = pin.frame(in: screen.visibleFrame)
            occupied.append(frame)
            let window = windows[pin.id] ?? DesktopWidgetWindow()
            guard window.dragOffset == nil else { continue }
            let theme = owner.store.popupTheme(on: screen.dockKey)
            window.show(pin: pin, hub: owner.hub, theme: theme, frame: frame, desktop: self)
            windows[pin.id] = window
            if owner.popup.key == key(pin.id) { owner.popup.updateTheme(theme, on: screen.dockKey) }
        }
    }

    fileprivate func drag(_ id: UUID, from start: CGPoint, ended: Bool) {
        guard let window = windows[id] else { return }
        let point = NSEvent.mouseLocation
        // SwiftUI provides the original grab point from the top left. By
        // the first drag event the pointer has already moved several points.
        let offset = window.dragOffset ?? CGPoint(x: start.x, y: window.frame.height - start.y)
        if window.dragOffset == nil, owner?.popup.key == key(id) { owner?.popup.hide(immediate: true) }
        let origin = CGPoint(x: point.x - offset.x, y: point.y - offset.y)
        window.setFrameOrigin(origin)
        window.dragOffset = ended ? nil : offset
        guard ended, let i = pins.firstIndex(where: { $0.id == id }),
              let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? window.screen ?? NSScreen.main else { return }
        var pin = pins[i]
        pin.display = screen.dockKey
        pin.place(origin: origin, in: screen.visibleFrame)
        pins[i] = pin
        savePins()
        refresh()
    }

    fileprivate func cancelDrag(_ id: UUID) {
        guard let window = windows[id], window.dragOffset != nil else { return }
        window.dragOffset = nil
        refresh()
    }

    private func key(_ id: UUID) -> String { "desktop-" + id.uuidString }

    fileprivate func open(_ id: UUID, configure: Bool = false) {
        guard let owner, !owner.resting, !owner.capturing, let window = windows[id], let screen = window.screen,
              let pin = pins.first(where: { $0.id == id }) else { return }
        let store = owner.store, entry = pin.entry
        let profile = store.options.profiles.first { $0.id == pin.profile }
        let theme = store.popupTheme(on: screen.dockKey)
        let close = { [weak owner] in owner?.popup.hide() }
        let source = window.frame
        let area = screen.visibleFrame
        let size: CGSize
        if configure {
            owner.popup.hide(immediate: true)
            if entry.localID != nil {
                store.viewLocalWidgets = true
                owner.openSettings(.dockWidgets)
                return
            }
            if let profile, profile.items.contains(where: { $0.id == entry.id }) {
                store.options.selected = profile.id
                store.editing = entry.id
                owner.openSettings(.dockSpaces)
                return
            }
            size = CGSize(width: 490, height: 326)
        } else if let local = entry.localID {
            let recipe = store.local.find(local)?.recipe.dimensions ?? CGSize(width: 320, height: 214)
            size = CGSize(width: recipe.width + 28, height: recipe.height + 54)
        } else if let widget = entry.widget {
            if widget == .windows { store.toggleWindows(); return }
            if widget == .picker { DockColorPicker.pick(owner.hub.shots); return }
            size = widget.popupSize(for: owner.hub)
        } else { return }
        let edge: DockEdge = source.maxX + size.width + 20 < area.maxX ? .left :
            (source.minX - size.width - 20 > area.minX ? .right : .bottom)
        let shown = owner.popup.show(key(id), display: screen.dockKey, screen: area, size: size,
                                     source: source, edge: edge, theme: theme, style: store.options.popover,
                                     animate: !owner.still) {
            DesktopWidgetCard(desktop: self, hub: owner.hub, id: id, theme: theme, editing: configure,
                              configure: { [weak self] in self?.open(id, configure: true) },
                              close: { close() })
        }
        if shown && !configure { owner.useWidget(entry) }
    }
}

private final class DesktopWidgetWindow: GlassPanel {
    private static let restingLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    override var canBecomeMain: Bool { false }
    override var canBecomeKey: Bool { false }
    private var snapshot: DesktopWidgetSnapshot?
    private var flashJob: Task<Void, Never>?
    private weak var desktop: DesktopWidgets?
    private var occlusionJob: Task<Void, Never>?
    private(set) var covered = false
    var dragOffset: CGPoint? {
        didSet { if (oldValue == nil) != (dragOffset == nil) { updateVisibility() } }
    }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        backgroundColor = .clear
        isOpaque = false
        isMovable = false
        hasShadow = true
        animationBehavior = .none
        level = Self.restingLevel
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged(_:)),
            name: NSWindow.didChangeOcclusionStateNotification, object: self)
    }

    // Never order the window out: it must be able to announce its own return.
    // Ignore brief occlusion during a drag, Space change or crossing window.
    @objc private func occlusionChanged(_ note: Notification) { updateVisibility() }
    private func updateVisibility() {
        let hidden = !occlusionState.contains(.visible) && dragOffset == nil
        guard desktop != nil, hidden != covered else {
            occlusionJob?.cancel()
            occlusionJob = nil
            return
        }
        guard occlusionJob == nil else { return }
        occlusionJob = Task { [weak self] in
            if hidden {
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                // Let an in-flight local command deliver its result before
                // removing the tile from the recurring refresh schedule.
                if let id = self?.snapshot?.pin.entry.localID, let local = self?.desktop?.owner?.store.local,
                   local.readings[id]?.busy == true {
                    for await readings in local.$readings.values {
                        if readings[id]?.busy != true { break }
                    }
                }
            }
            guard !Task.isCancelled, let self else { return }
            occlusionJob = nil
            covered = hidden
            desktop?.owner?.desktopVisibilityChanged()
        }
    }

    func show(pin: DesktopPin, hub: Hub, theme: DockTheme, frame: CGRect, desktop: DesktopWidgets) {
        self.desktop = desktop
        let next = DesktopWidgetSnapshot(pin: pin, frame: frame, theme: theme, language: hub.language)
        if self.frame != frame { setFrame(frame, display: true) }
        if snapshot != next {
            let face = DesktopWidgetFace(snapshot: next, hub: hub, desktop: desktop)
            if let host = contentView as? NSHostingView<DesktopWidgetFace> {
                host.rootView = face
            } else {
                let host = DesktopWidgetHost(rootView: face)
                host.sizingOptions = []
                host.frame = CGRect(origin: .zero, size: frame.size)
                contentView = host
            }
            snapshot = next
        }
        if !isVisible { orderFrontRegardless() }
        updateVisibility()
    }

    /// Indicate the pin's position without hiding other applications.
    func flash() {
        flashJob?.cancel()
        level = .floating
        orderFrontRegardless()
        flashJob = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1800)) } catch { return }
            self?.level = Self.restingLevel
        }
    }

    func dismiss() {
        flashJob?.cancel()
        desktop = nil
        occlusionJob?.cancel()
        occlusionJob = nil
        orderOut(nil)
        contentView = nil
    }
}

/// A nonactivating desktop window must accept the grab even when another
/// application owns the keyboard.
private final class DesktopWidgetHost: NSHostingView<DesktopWidgetFace> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct DesktopWidgetSnapshot: Equatable {
    let pin: DesktopPin
    let frame: CGRect
    let theme: DockTheme
    let language: AppLanguage
}

private struct DesktopWidgetFace: View {
    let snapshot: DesktopWidgetSnapshot
    let hub: Hub
    let desktop: DesktopWidgets
    private var pin: DesktopPin { snapshot.pin }
    @GestureState private var dragging = false

    var body: some View {
        let frame = snapshot.frame, theme = snapshot.theme
        let inset = max(6, (frame.height * 0.12).rounded())
        let size = frame.insetBy(dx: inset, dy: inset).size
        let radius = theme.pixel ? 6 : min(33, frame.height * 0.26)
        let configure = tr("Налаштувати", "Configure", "Настроить")
        let remove = tr("Прибрати з робочого столу", "Remove from desktop", "Убрать с рабочего стола")
        ZStack {
            DockCardFinish(theme: theme, corner: radius, source: theme.optical ? .panel(frame) : nil)
                .padding(1)
            Group {
                if let widget = pin.entry.widget {
                    DockWidgetTile(hub: hub, entry: pin.entry, widget: widget,
                                   theme: theme, size: size, live: true)
                } else if let id = pin.entry.localID {
                    LocalWidgetTile(manager: hub.dock.local, id: id, theme: theme, vertical: false)
                }
            }
            .frame(width: size.width, height: size.height)
            .allowsHitTesting(false)
        }
        .frame(width: frame.width, height: frame.height)
        .environment(\.locale, snapshot.language.locale)
        .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .local)
            .updating($dragging) { _, active, _ in active = true }
            .onChanged { desktop.drag(pin.id, from: $0.startLocation, ended: false) }
            .onEnded { desktop.drag(pin.id, from: $0.startLocation, ended: true) }
            .exclusively(before: TapGesture().onEnded { desktop.open(pin.id) }))
        // Cancellation resets GestureState but does not call onEnded.
        .onChange(of: dragging) { _, active in
            if !active { desktop.cancelDrag(pin.id) }
        }
        .contextMenu {
            Button(configure) { desktop.open(pin.id, configure: true) }
            Menu(tr("Розмір", "Size", "Размер")) {
                ForEach([75, 100, 125, 150, 200], id: \.self) { value in
                    Button {
                        desktop.resize(pin.id, scale: Double(value) / 100)
                    } label: {
                        if Int((pin.scale * 100).rounded()) == value {
                            Label("\(value)%", systemImage: "checkmark")
                        } else { Text("\(value)%") }
                    }
                }
            }
            Divider()
            Button(remove) { desktop.remove(pin.id) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pin.entry.label)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { desktop.open(pin.id) }
        .accessibilityAction(named: Text(configure)) { desktop.open(pin.id, configure: true) }
        .accessibilityAction(named: Text(remove)) { desktop.remove(pin.id) }
    }
}

private struct DesktopWidgetCard: View {
    @ObservedObject var desktop: DesktopWidgets
    let hub: Hub
    let id: UUID
    let theme: DockTheme
    let editing: Bool
    let configure: () -> Void
    let close: () -> Void

    var body: some View {
        if let pin = desktop.pins.first(where: { $0.id == id }) {
            if let widget = pin.entry.widget {
                if editing {
                    VStack(spacing: 10) {
                        DockPopoverTitle(title: pin.entry.label, symbol: widget.symbol, close: close)
                        ScrollView {
                            VStack(spacing: 12) {
                                HStack {
                                    Text(tr("Розмір", "Size", "Размер"))
                                    Slider(value: Binding(get: { pin.scale }, set: { desktop.resize(id, scale: $0) }),
                                           in: 0.65...2, step: 0.05)
                                    Text("\(Int((pin.scale * 100).rounded()))%").monospacedDigit()
                                }
                                DockWidgetConfiguration(store: hub.dock, entry: pin.entry, profile: pin.profile, widget: widget)
                            }
                        }
                    }.padding(16)
                } else {
                    DockWidgetPanel(hub: hub, store: hub.dock, entry: pin.entry, widget: widget,
                                    profile: pin.profile, configure: configure, close: close)
                }
            } else if let local = pin.entry.localID {
                LocalWidgetPanel(manager: hub.dock.local, id: local, theme: theme, configure: configure, close: close)
            }
        }
    }
}
