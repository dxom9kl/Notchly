import AppKit
import SwiftUI

/// Notchly's part of the menu bar: the hamster with the monitor's numbers and, to its left, an empty
/// item that gets longer than the screen and pushes the icons of other apps out of sight.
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

    /// `configure` prepares every new button for clicks.
    init(options: PanelOptions.MenuBar, configure: @escaping (NSStatusBarButton) -> Void) {
        self.options = options
        self.configure = configure
        // The user can have moved icons around the hamster, so a normal start keeps the saved places.
        if options.hidesIcons && Self.place(of: Self.spacer) == nil { Self.takePlaces() }
        build()
    }

    /// The icons on the left of this line are the hidden ones.
    var edge: CGFloat? { spacer?.button?.window?.frame.minX }

    /// Brings the hidden icons back for a moment. The numbers leave them more room.
    var revealed = false {
        didSet {
            guard revealed != oldValue else { return }
            spacer?.length = revealed ? 1 : Self.hiding
            draw()
        }
    }

    func apply(_ options: PanelOptions.MenuBar) {
        let old = self.options
        guard options != old else { return }
        self.options = options
        if options.hidesIcons != old.hidesIcons {
            options.hidesIcons ? Self.takePlaces() : Self.returnPlaces()
            build()
        } else if (options.icon || options.monitor) != (item != nil) {
            build()
        } else {
            draw()
        }
    }

    func show(_ load: SystemLoad?) {
        self.load = load
        if options.monitor { draw() }
    }

    /// True when the point, in the button's window, is on the numbers and not on the hamster.
    func isMonitor(at point: CGPoint) -> Bool {
        guard options.monitor, !revealed, let button = item?.button else { return false }
        let start = (button.bounds.width - (button.image?.size.width ?? 0)) / 2
        return button.convert(point, from: nil).x > start + MenuBarFace.start(icon: options.icon) - 2
    }

    private func build() {
        for item in [spacer, item].compactMap({ $0 }) { NSStatusBar.system.removeStatusItem(item) }
        item = nil
        spacer = nil
        if options.icon || options.monitor {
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
            let item = NSStatusBar.system.statusItem(withLength: revealed ? 1 : Self.hiding)
            item.autosaveName = Self.spacer
            item.button?.setAccessibilityElement(false)
            spacer = item
        }
    }

    private func draw() {
        let load = options.monitor && !(revealed && options.icon) ? load ?? SystemLoad() : nil
        let image = MenuBarFace.image(icon: options.icon, load: load)
        // The description contains every number, so the same one means the same picture.
        if item?.button?.image?.accessibilityDescription != image.accessibilityDescription { item?.button?.image = image }
    }

    // macOS keeps the place of every item in the app's settings, counted from the right end of the bar.
    private static func key(_ name: String) -> String { "NSStatusItem Preferred Position \(name)" }
    private static func place(of name: String) -> Double? { UserDefaults.standard.object(forKey: key(name)) as? Double }

    /// Both items stand right beside the system's own icons, so that everything else is on their left.
    private static func takePlaces() {
        UserDefaults.standard.set(place(of: main), forKey: "panel.menuBar.place")
        UserDefaults.standard.set(0.0, forKey: key(main))
        UserDefaults.standard.set(1.0, forKey: key(spacer))
    }

    private static func returnPlaces() {
        UserDefaults.standard.set(UserDefaults.standard.object(forKey: "panel.menuBar.place"), forKey: key(main))
        UserDefaults.standard.removeObject(forKey: key(spacer))
    }
}

/// The picture for the menu bar. Its colors follow the bar, which can be dark or light.
enum MenuBarFace {
    private static let column: CGFloat = 32, side: CGFloat = 19, height: CGFloat = 22

    static func start(icon: Bool) -> CGFloat { icon ? side + 4 : 0 }

    static func image(icon: Bool, load: SystemLoad?) -> NSImage {
        let start = start(icon: icon)
        let columns = load.map { load in
            [("CPU", SystemLoad.percent(load.processor), load.processorLevel),
             ("RAM", SystemLoad.percent(load.memory), load.memoryLevel)] +
                (load.temperature == nil ? [] : [("TEMP", load.degrees, load.temperatureLevel)])
        } ?? []
        let width = columns.isEmpty ? side : start + CGFloat(columns.count) * column
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            if icon {
                NotchlyMark.artwork.draw(in: NSRect(x: 0, y: (height - side) / 2, width: side, height: side))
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
        image.accessibilityDescription = (["Notchly"] + columns.map { "\($0.0) \($0.1)" }).joined(separator: ", ")
        return image
    }

    private static func write(_ text: String, size: CGFloat, color: NSColor, in area: NSRect, y: CGFloat) {
        let plain = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
        let font = plain.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? plain
        let line = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        line.draw(at: NSPoint(x: area.midX - line.size().width / 2, y: y))
    }
}
