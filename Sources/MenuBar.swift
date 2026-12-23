import AppKit
import SwiftUI

/// The status item owns the drawer button. Only macOS 26 and earlier use a spacer.
@MainActor
final class MenuBar {
    // The first item had this name before 1.6.0 too, so the icon stays where the user put it.
    private static let main = "Item-0", spacer = "NotchlySpacer"
    private static let hiding: CGFloat = 10_000

    private(set) var item: NSStatusItem?
    private var spacer: NSStatusItem?
    private var options: PanelOptions.MenuBar
    private var load: SystemLoad?
    private let configure: (NSStatusBarButton) -> Void
    private var left: [MenuBarIcons.Icon] = []
    private var right: [MenuBarIcons.Icon] = []
    private var layout: MenuBarLayout?
    private var open: (MenuBarIcons.Icon) -> Void = { _ in }
    private var needsItem: Bool { options.icon || options.monitor || options.hidesIcons }

    /// `configure` prepares every new button for clicks.
    init(options: PanelOptions.MenuBar, configure: @escaping (NSStatusBarButton) -> Void) {
        self.options = options
        self.configure = configure
        build()
    }

    var hides: Bool { options.hidesIcons }

    /// The icons on the left of this line are the hidden ones. Nil until they are out of sight.
    var edge: CGFloat? {
        guard !revealed, let frame = spacer?.button?.window?.frame, frame.width > 1000 else { return nil }
        return frame.minX
    }

    /// Brings the hidden icons back for a moment. The numbers leave them more room.
    var revealed = false {
        didSet {
            guard revealed != oldValue else { return }
            guard !MenuVisibilityAPI.modern else { return }
            if revealed { left.removeAll(); right.removeAll() }
            // While the icons were visible, the user can have moved the hamster to their side.
            if (needsItem != (item != nil)) || (!revealed && hides && item != nil && !Self.places.inOrder) { return build() }
            sizeDivider()
            draw()
        }
    }

    /// A visible divider gives the user a real target for a ⌘-drag, even
    /// when both the hamster and the monitor are switched off.
    private func sizeDivider() {
        guard let spacer else { return }
        spacer.button?.title = revealed ? "│" : ""
        spacer.length = revealed ? 16 : Self.hiding
    }

    func restoreDivider() {
        guard hides else { return }
        var places = Self.places
        places.restoreDivider()
        build(places: places)
    }

    func apply(_ options: PanelOptions.MenuBar) {
        let old = self.options
        guard options != old else { return }
        self.options = options
        if !options.hidesIcons { left.removeAll(); right.removeAll() }
        let needsPlace = options.monitor && Self.places.hamster == nil
        if options.hidesIcons != old.hidesIcons || needsItem != (item != nil) || needsPlace {
            build()
        } else {
            draw()
        }
    }

    func show(_ load: SystemLoad?) {
        self.load = load
        if options.monitor { draw() }
    }

    /// Draw the shortcuts in the same item, so they cannot slip behind the divider.
    func setPins(left: [MenuBarIcons.Icon], right: [MenuBarIcons.Icon], open: @escaping (MenuBarIcons.Icon) -> Void) {
        self.open = open
        func same(_ a: MenuBarIcons.Icon, _ b: MenuBarIcons.Icon) -> Bool {
            a.id == b.id && a.name == b.name && a.image === b.image
        }
        let changed = !self.left.elementsEqual(left, by: same) || !self.right.elementsEqual(right, by: same)
        self.left = hides && !revealed ? left : []
        self.right = hides && !revealed ? right : []
        draw(force: changed)
    }

    func target(at point: CGPoint) -> MenuBarLayout.Target? {
        guard let layout, let button = item?.button else { return nil }
        let start = (button.bounds.width - (button.image?.size.width ?? 0)) / 2
        return layout.hit(button.convert(point, from: nil).x - start)
    }

    func openPinned(_ target: MenuBarLayout.Target) {
        switch target {
        case .left(let i) where left.indices.contains(i): open(left[i])
        case .right(let i) where right.indices.contains(i): open(right[i])
        default: break
        }
    }

    var drawerRect: NSRect {
        guard let layout, let button = item?.button else { return .zero }
        let x = (button.bounds.width - layout.width) / 2 + layout.drawerX
        return NSRect(x: x, y: 0, width: MenuBarLayout.button, height: button.bounds.height)
    }

    private func build(places saved: MenuBarPlaces? = nil) {
        var places = saved ?? Self.places
        // In 27 the old wide separator just forces the entire bar into Apple's « overflow.
        let divider = options.hidesIcons && !MenuVisibilityAPI.modern
        places.update(hides: divider, numbers: options.monitor || options.hidesIcons)
        for item in [spacer, item].compactMap({ $0 }) { NSStatusBar.system.removeStatusItem(item) }
        item = nil
        spacer = nil
        // A running app loses the saved place of every item that it removes. So the places are written
        // here, after the old items are gone and before the new ones look for them.
        Self.places = places
        if needsItem {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.autosaveName = Self.main
            if let button = item.button {
                button.imagePosition = .imageOnly
                configure(button)
            }
            self.item = item
            draw()
        }
        if divider {
            let item = NSStatusBar.system.statusItem(withLength: 16)
            item.autosaveName = Self.spacer
            item.button?.setAccessibilityElement(false)
            spacer = item
            sizeDivider()
        }
    }

    private func draw(force: Bool = false) {
        guard let button = item?.button else { return }
        let load = options.monitor && !(revealed && options.icon) ? load ?? SystemLoad() : nil
        let screen = button.window?.screen ?? NSScreen.main
        let budget = (screen?.auxiliaryTopRightArea?.width ?? (screen?.frame.width ?? 1200) / 2) * 0.52
        let fixed = (options.icon ? 23 : 0) + (options.hidesIcons ? 22 : 0) + (load == nil ? 0 : 96)
        let capacity = min(10, max(2, Int((budget - CGFloat(fixed)) / MenuBarPins.pitch)))
        let fit = MenuBarLayout.fit(left: left.count, right: right.count, capacity: capacity)
        let image = MenuBarFace.image(icon: options.icon, load: load, left: Array(left.prefix(fit.left)),
                                      right: Array(right.prefix(fit.right)), drawer: options.hidesIcons)
        layout = MenuBarFace.layout(icon: options.icon, load: load, left: fit.left, right: fit.right, drawer: options.hidesIcons)
        // The description contains every number, so the same one means the same picture.
        if force || button.image?.accessibilityDescription != image.accessibilityDescription || button.image?.size != image.size {
            button.image = image
        }
    }

    /// macOS keeps the place of every item in the app's settings and updates it when the user drags one.
    private static var places: MenuBarPlaces {
        get {
            let read = { (name: String) in UserDefaults.standard.object(forKey: name) as? Double }
            return MenuBarPlaces(hamster: read(key(main)), line: read(key(spacer)), before: read("panel.menuBar.place"))
        }
        set {
            UserDefaults.standard.set(newValue.hamster, forKey: key(main))
            UserDefaults.standard.set(newValue.line, forKey: key(spacer))
            UserDefaults.standard.set(newValue.before, forKey: "panel.menuBar.place")
        }
    }

    private static func key(_ name: String) -> String { "NSStatusItem Preferred Position \(name)" }
}

/// The picture for the menu bar. Its colors follow the bar, which can be dark or light.
enum MenuBarFace {
    private static let column = MenuBarLayout.column, side = MenuBarLayout.mark, height: CGFloat = 22

    static func layout(icon: Bool, load: SystemLoad?, left: Int, right: Int, drawer: Bool) -> MenuBarLayout {
        MenuBarLayout(leftCount: left, rightCount: right, drawer: drawer, icon: icon,
                      columns: load.map { $0.temperature == nil ? 2 : 3 } ?? 0)
    }

    static func image(icon: Bool, load: SystemLoad?, left: [MenuBarIcons.Icon] = [],
                      right: [MenuBarIcons.Icon] = [], drawer: Bool = false) -> NSImage {
        let layout = layout(icon: icon, load: load, left: left.count, right: right.count, drawer: drawer)
        let columns = load.map { load in
            [("CPU", SystemLoad.percent(load.processor), load.processorLevel),
             ("RAM", SystemLoad.percent(load.memory), load.memoryLevel)] +
                (load.temperature == nil ? [] : [("TEMP", load.degrees, load.temperatureLevel)])
        } ?? []
        let image = NSImage(size: NSSize(width: layout.width, height: height), flipped: false) { _ in
            for (pins, offset) in [(left, CGFloat.zero), (right, layout.rightX)] {
                for (index, pin) in pins.enumerated() {
                    let x = offset + CGFloat(index) * MenuBarPins.pitch + (MenuBarPins.pitch - side) / 2
                    pin.image.draw(in: NSRect(x: x, y: (height - side) / 2, width: side, height: side))
                }
            }
            if drawer {
                let x = layout.drawerX + MenuBarLayout.button / 2
                let path = NSBezierPath()
                path.lineWidth = 2
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.move(to: .init(x: x - 4.5, y: 13))
                path.line(to: .init(x: x, y: 8.5))
                path.line(to: .init(x: x + 4.5, y: 13))
                NSColor.labelColor.setStroke()
                path.stroke()
            }
            if icon {
                NotchlyMark.artwork.draw(in: NSRect(x: layout.markX, y: (height - side) / 2, width: side, height: side))
            }
            for (index, value) in columns.enumerated() {
                let area = NSRect(x: layout.monitorX + CGFloat(index) * column, y: 0, width: column, height: height)
                let color: NSColor = switch value.2 {
                case .calm: .labelColor
                case .raised: .systemOrange
                case .high: .systemRed
                }
                write(value.0, size: 7.5, color: .secondaryLabelColor, in: area, y: 13)
                write(value.1, size: 11, color: color, in: area, y: 1)
            }
            return true
        }
        image.cacheMode = .never
        let center = drawer ? [tr("Приховані значки", "Hidden icons"), "Notchly"] : ["Notchly"]
        let stats = columns.map { "\($0.0) \($0.1)" }
        image.accessibilityDescription = (left.map(\.name) + center + stats + right.map(\.name)).joined(separator: ", ")
        return image
    }

    private static func write(_ text: String, size: CGFloat, color: NSColor, in area: NSRect, y: CGFloat) {
        let plain = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
        let font = plain.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? plain
        let line = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        line.draw(at: NSPoint(x: area.midX - line.size().width / 2, y: y))
    }
}
