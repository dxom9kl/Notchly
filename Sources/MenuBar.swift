import AppKit
import SwiftUI

/// Notchly's part of the menu bar: the hamster with the monitor's numbers and, to its left, an empty
/// item that gets longer than the screen and pushes the other icons out of sight.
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
    private var pins: [MenuBarIcons.Icon] = []
    private var open: (MenuBarIcons.Icon) -> Void = { _ in }
    private var needsItem: Bool { options.icon || options.monitor || !pins.isEmpty }

    /// `configure` prepares every new button for clicks.
    init(options: PanelOptions.MenuBar, configure: @escaping (NSStatusBarButton) -> Void) {
        self.options = options
        self.configure = configure
        build()
    }

    var hides: Bool { spacer != nil }

    /// The icons on the left of this line are the hidden ones. Nil until they are out of sight.
    var edge: CGFloat? {
        guard !revealed, let frame = spacer?.button?.window?.frame, frame.width > 1000 else { return nil }
        return frame.minX
    }

    /// Brings the hidden icons back for a moment. The numbers leave them more room.
    var revealed = false {
        didSet {
            guard revealed != oldValue else { return }
            if revealed { pins.removeAll() }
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
        if !options.hidesIcons { pins.removeAll() }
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
    func setPins(_ icons: [MenuBarIcons.Icon], open: @escaping (MenuBarIcons.Icon) -> Void) {
        self.open = open
        let next = hides && !revealed ? icons : []
        let changed = !pins.elementsEqual(next) { $0.id == $1.id && $0.name == $1.name && $0.image === $1.image }
        pins = next
        guard changed else { return }
        if needsItem != (item != nil) { build() } else { draw(force: true) }
    }

    func openPinned(at point: CGPoint) -> Bool {
        guard !pins.isEmpty, let button = item?.button else { return false }
        let start = (button.bounds.width - (button.image?.size.width ?? 0)) / 2
        guard let index = MenuBarPins.index(at: button.convert(point, from: nil).x - start, count: pins.count) else { return false }
        open(pins[index])
        return true
    }

    /// True when the point, in the button's window, is on the numbers and not on the hamster.
    func isMonitor(at point: CGPoint) -> Bool {
        guard options.monitor, !revealed, let button = item?.button else { return false }
        let start = (button.bounds.width - (button.image?.size.width ?? 0)) / 2
        return button.convert(point, from: nil).x > start + CGFloat(pins.count) * MenuBarPins.pitch + MenuBarFace.start(icon: options.icon) - 2
    }

    private func build(places saved: MenuBarPlaces? = nil) {
        var places = saved ?? Self.places
        places.update(hides: options.hidesIcons, numbers: options.monitor)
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
        if options.hidesIcons {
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
        let image = MenuBarFace.image(icon: options.icon, load: load, pins: pins)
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
    private static let column: CGFloat = 32, side: CGFloat = 19, height: CGFloat = 22

    static func start(icon: Bool) -> CGFloat { icon ? side + 4 : 0 }

    static func image(icon: Bool, load: SystemLoad?, pins: [MenuBarIcons.Icon] = []) -> NSImage {
        let offset = CGFloat(pins.count) * MenuBarPins.pitch
        let start = offset + start(icon: icon)
        let columns = load.map { load in
            [("CPU", SystemLoad.percent(load.processor), load.processorLevel),
             ("RAM", SystemLoad.percent(load.memory), load.memoryLevel)] +
                (load.temperature == nil ? [] : [("TEMP", load.degrees, load.temperatureLevel)])
        } ?? []
        let width = columns.isEmpty ? offset + (icon ? side : 0) : start + CGFloat(columns.count) * column
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            for (index, pin) in pins.enumerated() {
                let x = CGFloat(index) * MenuBarPins.pitch + (MenuBarPins.pitch - side) / 2
                pin.image.draw(in: NSRect(x: x, y: (height - side) / 2, width: side, height: side))
            }
            if icon {
                NotchlyMark.artwork.draw(in: NSRect(x: offset, y: (height - side) / 2, width: side, height: side))
            }
            for (index, value) in columns.enumerated() {
                let area = NSRect(x: start + CGFloat(index) * column, y: 0, width: column, height: height)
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
        image.accessibilityDescription = (pins.map(\.name) + ["Notchly"] + columns.map { "\($0.0) \($0.1)" }).joined(separator: ", ")
        return image
    }

    private static func write(_ text: String, size: CGFloat, color: NSColor, in area: NSRect, y: CGFloat) {
        let plain = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
        let font = plain.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? plain
        let line = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        line.draw(at: NSPoint(x: area.midX - line.size().width / 2, y: y))
    }
}
