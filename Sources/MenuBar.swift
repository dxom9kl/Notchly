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
    private var awakeMark = AwakeMark.State()
    private var awakeDetail: String?
    private(set) var microphone = false
    var hideDuringMicrophone: Bool { options.hidesIcons && options.hideDuringMicrophone }
    private var open: (MenuBarIcons.Icon) -> Void = { _ in }
    private var needsItem: Bool { options.icon || options.monitor || options.hidesIcons }
    private var restoreWork: DispatchWorkItem?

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
        guard options != old else { checkItem(); return }
        self.options = options
        if !hideDuringMicrophone { microphone = false }
        if !options.hidesIcons { left.removeAll(); right.removeAll() }
        // A status item on macOS 27 is hosted remotely. Recreating it while
        // MenuBarAgent is updating its filter can strand it in overflow.
        let dividerChanged = !MenuVisibilityAPI.modern && (options.hidesIcons != old.hidesIcons ||
            (options.monitor && Self.places.hamster == nil))
        if dividerChanged || needsItem != (item != nil) {
            build()
        } else {
            checkItem()
            draw(force: true)
        }
    }

    /// Recover a lost binding without touching the user's layout or replacing
    /// a healthy item. A nil local window alone is normal on macOS 27.
    func checkItem() {
        guard MenuVisibilityAPI.modern, needsItem else { return }
        guard let item, let button = item.button else {
            if restoreWork == nil { scheduleCheck(rebuild: true) }
            return
        }
        if !item.isVisible { item.isVisible = true }
        if button.image == nil || button.target == nil {
            configure(button)
            draw(force: true)
        }
    }

    private func scheduleCheck(rebuild: Bool) {
        restoreWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            restoreWork = nil
            guard needsItem else { return }
            if item?.button == nil {
                if rebuild { build() }
            } else { checkItem() }
        }
        restoreWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
    }

    func restoreButton() {
        guard needsItem else { return }
        var places = Self.places
        if MenuVisibilityAPI.modern { places.hamster = 0 }
        build(places: places)
    }

    func show(_ load: SystemLoad?) {
        self.load = load
        if options.monitor { draw() }
    }

    /// A timer changes only the mark and its description, never the status item or its hit regions.
    func setAwakeMark(active: Bool, remainingFraction: Double?, detail: String? = nil) {
        let next = AwakeMark.State(active: active, remainingFraction: remainingFraction)
        let description = active ? detail : nil
        let changed = next.active != awakeMark.active || description != awakeDetail ||
            (options.icon && options.symbol == AwakeMark.orbit.rawValue && next.percent != awakeMark.percent)
        awakeMark = next
        awakeDetail = description
        if changed { draw(force: true) }
    }

    func showMicrophone(_ requested: Bool) {
        let show = requested && hideDuringMicrophone
        guard microphone != show else { return }
        microphone = show
        draw(force: true)
    }

    // The button may be hosted by the system without a local window.
    private var buttonFrame: NSRect? {
        guard let item, item.isVisible, let button = item.button, !button.isHiddenOrHasHiddenAncestor else { return nil }
        return button.window?.convertToScreen(button.convert(button.bounds, to: nil)) ?? button.accessibilityFrame()
    }

    /// The mark shares its button with pins and meters, so the button's centre can be far away.
    var awakeAnchor: NSRect? {
        guard let layout, let frame = buttonFrame, !frame.isEmpty else { return nil }
        guard layout.icon else { return frame }
        return NSRect(x: frame.midX - layout.width / 2 + layout.markX, y: frame.minY,
                      width: MenuBarLayout.mark, height: frame.height)
    }

    /// AppKit coordinates originate at the bottom of the main screen. AX starts at the top.
    var microphonePosition: MenuMicrophone.Position? {
        guard microphone, hideDuringMicrophone, let layout, layout.microphone,
              item?.button?.image?.size.width == layout.width, let frame = buttonFrame,
              let top = NSScreen.screens.first?.frame.maxY else { return nil }
        let bars = NSScreen.screens.map { screen in
            let right = screen.auxiliaryTopRightArea ?? screen.frame
            return CGRect(x: right.minX, y: top - screen.frame.maxY, width: right.width,
                          height: max(screen.safeAreaInsets.top, NSStatusBar.system.thickness))
        }
        return MenuMicrophone.Position(bars: bars,
            button: CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height),
            width: layout.width, center: layout.microphoneX + MenuBarLayout.microphoneWidth / 2)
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
        // The padding of the item belongs to the part beside it.
        return layout.hit(min(max(button.convert(point, from: nil).x - start, 0), layout.width - 0.01))
    }

    /// Whether the shortcut has found room in the bar.
    func draws(_ icon: MenuBarIcons.Icon) -> Bool {
        guard let layout else { return false }
        return (left.prefix(layout.leftCount) + right.prefix(layout.rightCount)).contains { $0.id == icon.id }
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
        restoreWork?.cancel()
        restoreWork = nil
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
            if !item.isVisible { item.isVisible = true }
            if let button = item.button {
                button.imagePosition = .imageOnly
                configure(button)
            }
            self.item = item
            draw()
            if MenuVisibilityAPI.modern { scheduleCheck(rebuild: false) }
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
        let fixed = MenuBarFace.layout(options: options, load: load, left: 0, right: 0, microphone: microphone).width
        let capacity = min(10, max(2, Int((budget - fixed) / MenuBarPins.pitch)))
        let fit = MenuBarLayout.fit(left: left.count, right: right.count, capacity: capacity)
        let image = MenuBarFace.image(options: options, load: load, left: Array(left.prefix(fit.left)),
                                      right: Array(right.prefix(fit.right)), microphone: microphone,
                                      awakeMark: awakeMark, awakeDetail: awakeDetail)
        layout = MenuBarFace.layout(options: options, load: load, left: fit.left, right: fit.right, microphone: microphone)
        // Metrics are part of the description. Mark changes explicitly force an update.
        if force || button.image?.accessibilityDescription != image.accessibilityDescription || button.image?.size != image.size {
            button.image = image
            button.setAccessibilityIdentifier(microphone ? MenuMicrophone.identifier : "Notchly.MenuBar")
            button.setAccessibilityLabel(image.accessibilityDescription)
            let actions = options.icon
                ? tr("Правий клік по значку — Awake · ⌃-клік — меню",
                     "Right-click the icon for Awake · ⌃-click for the menu",
                     "Правый клик по значку — Awake · ⌃-клик — меню")
                : tr("Правий клік для меню", "Right-click for menu")
            button.toolTip = [image.accessibilityDescription, actions]
                .compactMap { $0 }.joined(separator: "\n")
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
    typealias Options = PanelOptions.MenuBar
    private static let side = MenuBarLayout.mark, height: CGFloat = 22

    /// Some Macs don't tell their temperature.
    private static func metrics(_ options: Options, _ load: SystemLoad) -> [Options.Metric] {
        let known = options.metrics.filter { $0 != .temperature || load.temperature != nil }
        return known.isEmpty ? options.metrics : known
    }

    static func layout(options: Options, load: SystemLoad?, left: Int, right: Int, microphone: Bool = false) -> MenuBarLayout {
        MenuBarLayout(leftCount: left, rightCount: right, drawer: options.hidesIcons, icon: options.icon,
                      columns: load.map { metrics(options, $0).count } ?? 0,
                      columnWidth: options.face == .rings ? 23 : MenuBarLayout.column,
                      microphone: microphone && options.hidesIcons)
    }

    private struct Reading {
        let title, value: String
        let share: CGFloat
        let level: SystemLoad.Level
        let tint: NSColor
        init(_ metric: Options.Metric, _ load: SystemLoad) {
            switch metric {
            case .cpu:
                title = "CPU"; value = SystemLoad.percent(load.processor)
                share = load.processor; level = load.processorLevel; tint = .systemTeal
            case .ram:
                title = "RAM"; value = SystemLoad.percent(load.memory)
                share = load.memory; level = load.memoryLevel; tint = .systemPurple
            case .temperature:
                title = "TEMP"; value = load.degrees
                share = (load.temperature ?? 0) / 100; level = load.temperatureLevel; tint = .systemOrange
            }
        }

        var color: NSColor {
            switch level {
            case .calm: .labelColor
            case .raised: .systemOrange
            case .high: .systemRed
            }
        }
    }

    static let marks = ["rectangle.topthird.inset.filled","camera.viewfinder","command","circle.grid.2x2.fill","waveform","sparkles","moon.stars.fill"]
    static func mark(_ name:String?) -> NSImage? {
        guard let name,!name.isEmpty,name.utf8.count <= 96,
              let image = NSImage(systemSymbolName:name,accessibilityDescription:"Notchly") else { return nil }
        return image.withSymbolConfiguration(.init(pointSize:14,weight:.semibold))
    }
    private static func drawMark(_ name:String?, state: AwakeMark.State, in area:CGRect) {
        if let name, let mark = AwakeMark(rawValue: name), let context = NSGraphicsContext.current?.cgContext {
            mark.draw(in: area, context: context, state: state, color: NSColor.labelColor.cgColor)
            return
        }
        guard let image = mark(name),image.size.width>0,image.size.height>0 else {
            NotchlyMark.artwork.draw(in:area)
            return
        }
        let factor = min(1,min(area.width/image.size.width,area.height/image.size.height))
        let w = image.size.width*factor,h = image.size.height*factor
        let box = CGRect(x:area.midX-w/2,y:area.midY-h/2,width:w,height:h)
        NSGraphicsContext.saveGraphicsState()
        image.draw(in:box)
        NSColor.labelColor.setFill()
        box.fill(using:.sourceAtop)
        NSGraphicsContext.restoreGraphicsState()
    }

    static func image(options: Options, load: SystemLoad?, left: [MenuBarIcons.Icon] = [],
                      right: [MenuBarIcons.Icon] = [], microphone: Bool = false,
                      awakeMark: AwakeMark.State = .init(), awakeDetail: String? = nil) -> NSImage {
        let layout = layout(options: options, load: load, left: left.count, right: right.count, microphone: microphone)
        let columns = load.map { sample in metrics(options, sample).map { Reading($0, sample) } } ?? []
        let image = NSImage(size: NSSize(width: layout.width, height: height), flipped: false) { _ in
            for (pins, offset) in [(left, CGFloat.zero), (right, layout.rightX)] {
                for (index, pin) in pins.enumerated() {
                    let x = offset + CGFloat(index) * MenuBarPins.pitch + (MenuBarPins.pitch - side) / 2
                    pin.image.draw(in: NSRect(x: x, y: (height - side) / 2, width: side, height: side))
                }
            }
            if layout.microphone { MenuMicrophone.draw(x: layout.microphoneX) }
            if options.hidesIcons { drawTrigger(options.trigger, x: layout.drawerX + MenuBarLayout.button / 2) }
            if options.icon {
                drawMark(options.symbol, state: awakeMark, in:NSRect(x:layout.markX,y:(height-side)/2,width:side,height:side))
            }
            for (index, value) in columns.enumerated() {
                let column = layout.columnWidth
                let area = NSRect(x: layout.monitorX + CGFloat(index) * column, y: 0, width: column, height: height)
                draw(value, face: options.face, in: area)
            }
            return true
        }
        image.cacheMode = .never
        var center = options.hidesIcons ? [tr("Приховані значки", "Hidden icons"), "Notchly"] : ["Notchly"]
        if awakeMark.active {
            center.append(tr("Mac не засинає", "Keeping Mac awake", "Mac не засыпает"))
            if let awakeDetail, !awakeDetail.isEmpty { center.append(awakeDetail) }
        }
        if layout.microphone { center.insert(MenuMicrophone.title, at: 0) }
        let stats = columns.map { "\($0.title) \($0.value)" }
        image.accessibilityDescription = (left.map(\.name) + center + stats + right.map(\.name)).joined(separator: ", ")
        return image
    }

    private static func drawTrigger(_ trigger: Options.Trigger, x: CGFloat) {
        NSColor.labelColor.set()
        switch trigger {
        case .chevron:
            let path = NSBezierPath()
            path.lineWidth = 2
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: .init(x: x - 4.5, y: 13))
            path.line(to: .init(x: x, y: 8.5))
            path.line(to: .init(x: x + 4.5, y: 13))
            path.stroke()
        case .dots:
            for i in -1...1 {
                NSBezierPath(ovalIn: .init(x: x + CGFloat(i) * 5 - 1.65, y: 9.35, width: 3.3, height: 3.3)).fill()
            }
        case .tiles:
            for i in 0..<4 {
                let tile = CGRect(x: x - 6 + CGFloat(i % 2) * 7, y: 5 + CGFloat(i / 2) * 7, width: 5, height: 5)
                NSBezierPath(roundedRect: tile, xRadius: 1.45, yRadius: 1.45).fill()
            }
        }
    }

    private static func draw(_ reading: Reading, face: Options.Face, in area: NSRect) {
        let fraction = min(1, max(0, reading.share))
        let tint = reading.level == .high ? NSColor.systemRed : reading.tint
        switch face {
        case .classic:
            write(reading.title, size: 7.5, color: .secondaryLabelColor, in: area, y: 13)
            write(reading.value, size: 11, color: reading.color, in: area, y: 1)
        case .meters:
            for step in 0..<9 {
                let frame = CGRect(x: area.minX + 3 + 3 * CGFloat(step), y: 15, width: 2, height: 4.5)
                let lit = CGFloat(step) < (fraction * 9).rounded()
                (lit ? tint : NSColor.labelColor.withAlphaComponent(0.24)).setFill()
                NSBezierPath(roundedRect: frame, xRadius: 0.9, yRadius: 0.9).fill()
            }
            write(reading.value, size: 11, color: .labelColor, in: area, y: 1)
        case .rings:
            let center = CGPoint(x: area.midX, y: area.midY)
            let track = NSBezierPath(ovalIn: .init(x: center.x - 9, y: center.y - 9, width: 18, height: 18))
            track.lineWidth = 2
            NSColor.labelColor.withAlphaComponent(0.18).setStroke()
            track.stroke()
            if fraction > 0 {
                let arc = NSBezierPath()
                arc.lineWidth = 2
                arc.lineCapStyle = .round
                arc.appendArc(withCenter: center, radius: 9, startAngle: 90, endAngle: 90 - 360 * fraction, clockwise: true)
                tint.setStroke()
                arc.stroke()
            }
            let number = reading.value.trimmingCharacters(in: CharacterSet(charactersIn: "°%"))
            write(number, size: number.count >= 3 ? 7.5 : 9, color: .labelColor, in: area, y: number.count >= 3 ? 6.5 : 5.6)
        }
    }

    private static func write(_ text: String, size: CGFloat, color: NSColor, in area: NSRect, y: CGFloat) {
        let plain = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
        let font = plain.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? plain
        let line = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        line.draw(at: NSPoint(x: area.midX - line.size().width / 2, y: y))
    }
}
