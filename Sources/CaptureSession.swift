import AppKit
import Combine
import SwiftUI

/// What the tools and the picture below them share.
@MainActor
final class CaptureModel: ObservableObject {
    enum Phase { case choosing, editing, leaving }
    enum Act { case done, save, pin, words, cancel, whole }

    @Published var phase = Phase.choosing
    /// Without a tool the mouse moves things.
    @Published var tool: Mark.Kind?
    @Published var ink: Ink { didSet { restyle() } }
    /// A marker is yellow for most people, whatever they draw with otherwise.
    @Published var markerInk: Ink { didSet { restyle() } }
    @Published var size: Mark.Size { didSet { restyle() } }
    @Published var drawing = Drawing()
    @Published var selected: UUID?
    /// The chosen part is wanted as text, not as a picture.
    @Published var reads = false
    var act: (Act) -> Void = { _ in }
    var toolFrames: [String: CGRect] = [:]
    /// A text that is being typed changes together with the colors.
    var typing: (Ink, Mark.Size) -> Void = { _, _ in }

    /// Without the tools a picture is ready as soon as something is chosen.
    let draws: Bool

    init(_ options: PanelOptions.Shots) { (ink, markerInk, size, draws) = (options.ink, options.markerInk, options.size, options.draws) }

    var currentInk: Ink {
        get { tool == .marker ? markerInk : ink }
        set { if tool == .marker { markerInk = newValue } else { ink = newValue } }
    }

    /// The selected mark takes the new color and size too.
    private func restyle() {
        typing(ink, size)
        guard tool == nil, let id = selected, var mark = drawing.marks.first(where: { $0.id == id }) else { return }
        mark.ink = mark.kind == .marker ? markerInk : ink
        mark.size = size
        drawing.replace(mark)
    }
    func pick(_ next: Mark.Kind?) {
        tool = next
        selected = nil
    }
    func undo() { selected = nil; drawing.undo() }
    func redo() { selected = nil; drawing.redo() }
}

private final class CapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// From the shortcut to the finished picture: one window over every display, all with a picture of what was there.
@MainActor
final class CaptureSession {
    let model: CaptureModel
    private let source: ShotSource
    private let still: Bool
    private(set) var panels: [NSPanel] = []
    private(set) var views: [CaptureView] = []
    var deliver: (Capture) -> Void = { _ in }, read: (CGImage) -> Void = { _ in }, color: (String) -> Void = { _ in }
    var ended: () -> Void = {}
    private var over = false
    /// A picture from before is open once more.
    private var finished = false

    init(options: PanelOptions.Shots, source: ShotSource, still: Bool) {
        model = CaptureModel(options)
        self.source = source
        self.still = still
        model.act = { [weak self] in self?.act($0) }
    }

    func begin(_ screens: [FrozenScreen], start: CaptureKind, mouse: CGPoint = NSEvent.mouseLocation, level: NSWindow.Level = .screenSaver) {
        model.reads = start == .words
        for screen in screens { add(screen, level: level) }
        let first = views.first { $0.screen.frame.contains(mouse) } ?? views.first
        for view in views { view.appear(main: view === first) }
        first?.window?.makeKeyAndOrderFront(nil)
        first?.moved(to: first?.window.map { $0.convertPoint(fromScreen: mouse) } ?? .zero)
        if start == .screen, let first {
            first.choose(first.bounds)
            act(.done)
        }
    }

    /// Opens a finished picture once more, on a dark ground and as big as there is room.
    func edit(_ image: CGImage, on screen: NSScreen, camera: CGSize, level: NSWindow.Level = .screenSaver) {
        finished = true
        let size = screen.frame.size, room = CGSize(width: size.width - 120, height: size.height - camera.height - 190)
        let natural = CGSize(width: CGFloat(image.width) / screen.backingScaleFactor, height: CGFloat(image.height) / screen.backingScaleFactor)
        let fit = min(1, room.width / natural.width, room.height / natural.height)
        let shown = CGSize(width: natural.width * fit, height: natural.height * fit)
        let place = CGRect(x: ((size.width - shown.width) / 2).rounded(), y: (camera.height + 40 + (room.height - shown.height) / 2).rounded(), width: shown.width, height: shown.height)
        add(FrozenScreen(image: image, frame: screen.frame, camera: camera), level: level, picture: place)
        guard let view = views.first else { return }
        view.appear(main: false)
        view.window?.makeKeyAndOrderFront(nil)
        view.choose(place)
    }

    private func add(_ screen: FrozenScreen, level: NSWindow.Level, picture: CGRect? = nil) {
        let panel = CapturePanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = level
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let view = CaptureView(screen: screen, model: model, session: self, picture: picture, still: still)
        view.frame = CGRect(origin: .zero, size: screen.frame.size)
        panel.contentView = view
        panel.setFrame(screen.frame, display: false)
        panel.initialFirstResponder = view
        panels.append(panel)
        views.append(view)
        panel.orderFrontRegardless()
    }

    /// An area was chosen on one display, so the others are out.
    func chosen(on view: CaptureView, window: FrozenScreen.Window?) {
        for other in views where other !== view { other.leave() }
        let ready = model.reads || !model.draws && !finished
        guard let window else { if ready { act(.done) }; return }
        // A window alone looks better than a piece of the screen.
        Task { [weak self, weak view] in
            if let image = await self?.source.window(window.id) { view?.use(image, of: window) }
            if ready { self?.act(.done) }
        }
    }
    func picked(color hex: String) { finish { self.color(hex) } }

    func act(_ act: CaptureModel.Act) {
        guard !over, model.phase != .leaving else { return }
        let view = views.first { $0.area != nil } ?? views.first
        view?.endTyping()
        switch act {
        case .cancel: finish {}
        case .whole:
            guard let view = views.first(where: { $0.window?.isKeyWindow == true }) ?? views.first else { return }
            view.choose(view.bounds)
        case .words: if let image = view?.render() { finish { self.read(image) } }
        case .done where model.reads: if let image = view?.render() { finish { self.read(image) } }
        case .done, .save, .pin:
            guard let view, let area = view.area, let image = view.render() else { return }
            var capture = Capture(image: image, scale: CGFloat(image.width) / area.width)
            if case .save = act { capture.wish = .save }
            if case .pin = act {
                let frame = view.screen.frame
                capture.wish = .pin(CGRect(x: frame.minX + area.minX, y: frame.maxY - area.maxY, width: area.width, height: area.height))
            }
            if case .done = act { fly(image, from: view, capture) } else { finish { self.deliver(capture) } }
        }
    }

    /// The picture goes where it can be found afterwards: into the notch.
    private func fly(_ image: CGImage, from view: CaptureView, _ capture: Capture) {
        model.phase = .leaving
        guard !still else { return finish { self.deliver(capture) } }
        for other in views where other !== view { other.leave() }
        var capture = capture
        capture.flight = 0.3
        deliver(capture)
        view.fly(image) { [weak self] in self?.finish {} }
    }

    /// Somebody wants the next picture while this one still flies.
    func hurry() { if model.phase == .leaving { finish {} } }

    private func finish(_ result: () -> Void) {
        guard !over else { return }
        over = true
        model.phase = .leaving
        for panel in panels { panel.orderOut(nil); panel.contentView = nil }
        panels = []
        views = []
        result()
        ended()
    }
}

/// The picture of one display with everything that people do to it. Counts in points from the upper left corner.
@MainActor
final class CaptureView: NSView, NSTextViewDelegate {
    private enum Drag {
        case area(CGPoint), grip(Grip, CGRect), move(CGPoint, CGRect), draw(Mark), shift(Mark, CGPoint)
    }

    let screen: FrozenScreen
    private let model: CaptureModel
    private weak var session: CaptureSession?
    private let still: Bool
    /// Where a finished picture stands that somebody changes once more.
    private let place: CGRect?
    private(set) var area: CGRect?
    private var source: MarkPainter.Source
    private var drag: Drag?
    private var draft: Mark?
    private var hover: FrozenScreen.Window?
    private var mouse = CGPoint.zero
    private var editor: NSTextView?
    private var typed: Mark?
    private var watching: Any?

    private let picture = CALayer(), shade = CAShapeLayer(), outline = CAShapeLayer(), grips = CAShapeLayer(), chosenMark = CAShapeLayer()
    private let paper = PaperView(), front = LayerView()
    private let loupe: LoupeView
    private let label = SizeLabel()
    private var tools: ToolsHost?
    private var bar: NSHostingView<CaptureBar>?

    init(screen: FrozenScreen, model: CaptureModel, session: CaptureSession, picture place: CGRect?, still: Bool) {
        (self.screen, self.model, self.session, self.place, self.still) = (screen, model, session, place, still)
        source = MarkPainter.Source(image: screen.image, frame: place ?? CGRect(origin: .zero, size: screen.frame.size))
        loupe = LoupeView(image: screen.image, scale: CGFloat(screen.image.width) / screen.frame.width)
        super.init(frame: CGRect(origin: .zero, size: screen.frame.size))
        wantsLayer = true
        layer?.masksToBounds = true
        let whole = LayerView(frame: bounds)
        addSubview(whole)
        for layer in [picture, shade] { whole.layer?.addSublayer(layer) }
        picture.contents = screen.image
        picture.frame = place ?? bounds
        picture.contentsGravity = .resize
        shade.frame = bounds
        shade.fillRule = .evenOdd
        shade.fillColor = CGColor(gray: 0, alpha: 1)
        shade.opacity = 0
        paper.frame = bounds
        paper.draw = { [weak self] in self?.paint($0, $1) }
        addSubview(paper)
        front.frame = bounds
        addSubview(front)
        let lilac = CGColor(srgbRed: 185 / 255, green: 162 / 255, blue: 1, alpha: 1)
        for line in [outline, chosenMark, grips] {
            line.frame = bounds
            line.fillColor = nil
            line.strokeColor = lilac
            line.lineWidth = 1.5
            line.shadowColor = .black
            line.shadowOpacity = 0.5
            line.shadowRadius = 1.5
            line.shadowOffset = .zero
            front.layer?.addSublayer(line)
        }
        grips.fillColor = .white
        grips.lineWidth = 1.5
        chosenMark.lineDashPattern = [4, 3]
        chosenMark.lineWidth = 1
        for part in [label, loupe] as [NSView] { part.isHidden = true; addSubview(part) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseMoved, .cursorUpdate, .inVisibleRect], owner: self))
        watching = model.objectWillChange.sink { [weak self] _ in
            // The new values are there a moment later.
            DispatchQueue.main.async { self?.refresh() }
        }
        model.typing = { [weak self] ink, size in self?.restyle(ink, size) }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    // MARK: Showing

    /// The ground gets darker, and on the display with the mouse the notch says what to do.
    func appear(main: Bool) {
        updateShade()
        let dark: Float = place == nil ? 0.42 : 0.78
        fade(shade, to: dark, from: 0, 0.16)
        guard main else { return }
        let bar = NSHostingView(rootView: CaptureBar(model: model, camera: screen.camera, still: still))
        bar.frame = CGRect(x: (bounds.width - CaptureBar.size.width) / 2, y: 0, width: CaptureBar.size.width, height: screen.camera.height + CaptureBar.size.height)
        addSubview(bar)
        self.bar = bar
    }
    /// Nothing more to do on this display, so the apps on it get their clicks again.
    func leave() {
        window?.ignoresMouseEvents = true
        fade(shade, to: 0, 0.16)
        for part in [bar, tools, label, loupe, front, paper] as [NSView?] { part?.isHidden = true }
        fade(picture, to: 0, 0.16)
    }
    private func fade(_ layer: CALayer, to value: Float, from old: Float? = nil, _ seconds: Double) {
        guard !still else { layer.opacity = value; return }
        let change = CABasicAnimation(keyPath: "opacity")
        change.fromValue = old ?? layer.presentation()?.opacity ?? layer.opacity
        change.duration = seconds
        layer.opacity = value
        layer.add(change, forKey: "fade")
    }

    /// What is chosen, or the window under the mouse, stays as bright as it was.
    private func updateShade() {
        let path = CGMutablePath()
        path.addRect(bounds)
        if let area { path.addRect(area) } else if let hover { path.addRoundedRect(in: hover.frame, cornerWidth: 10, cornerHeight: 10) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shade.path = path
        let lines = CGMutablePath(), points = CGMutablePath()
        if let area {
            lines.addRect(area.insetBy(dx: -0.75, dy: -0.75))
            if model.phase == .editing, min(area.width, area.height) > 20 {
                for grip in Grip.allCases { points.addEllipse(in: CGRect(origin: grip.place(on: area), size: .zero).insetBy(dx: -4, dy: -4)) }
            }
        } else if let hover { lines.addRoundedRect(in: hover.frame.insetBy(dx: 1, dy: 1), cornerWidth: 9, cornerHeight: 9) }
        outline.path = lines
        outline.lineWidth = area == nil ? 2.5 : 1.5
        grips.path = points
        let selected = model.drawing.marks.first { $0.id == model.selected }
        chosenMark.path = selected.map { CGPath(roundedRect: $0.frame.insetBy(dx: -5, dy: -5), cornerWidth: 5, cornerHeight: 5, transform: nil) }
        CATransaction.commit()
    }

    private func updateLabel() {
        let frame = area ?? hover?.frame
        label.isHidden = frame == nil || model.phase == .leaving
        guard let frame else { return }
        let size = "\(Int((frame.width * source.scale).rounded())) × \(Int((frame.height * source.scale).rounded()))"
        label.show(area == nil && hover?.app.isEmpty == false ? "\(hover!.app)  ·  \(size)" : size)
        let above = frame.minY - label.frame.height - 8
        label.setFrameOrigin(CGPoint(x: min(max(frame.minX, 6), bounds.width - label.frame.width - 6), y: above >= screen.camera.height + 2 ? above : frame.minY + 8))
    }

    /// Follows what the tools have changed.
    private func refresh() {
        guard model.phase != .leaving else { return }
        paper.needsDisplay = true
        updateShade()
        cursor(at: mouse).set()
    }

    private func updateTools() {
        guard model.phase == .editing, let area, !model.reads else { tools?.removeFromSuperview(); tools = nil; return }
        let size = CaptureTools.size, origin = Area.tools(size, for: area, in: bounds, top: screen.camera.height + 6), above = origin.y < area.minY
        if tools == nil {
            let host = ToolsHost(rootView: CaptureTools(model: model, above: above, still: still))
            host.frame = CGRect(origin: origin, size: size)
            addSubview(host)
            tools = host
        }
        tools?.rootView = CaptureTools(model: model, above: above, still: still)
        tools?.setFrameOrigin(origin)
    }

    // MARK: Drawing

    /// With marks or a window alone the paper shows the picture again, otherwise the one below is enough.
    private func paint(_ dirty: CGRect, _ context: CGContext) {
        guard let area, model.phase != .choosing else { return }
        let marks = model.drawing.marks.map { mark in draft?.id == mark.id ? draft! : mark }.filter { $0.id != typed?.id }
        let all = marks + (draft.map { new in marks.contains { $0.id == new.id } ? [] : [new] } ?? [])
        let part = dirty.intersection(area)
        guard !part.isEmpty, !all.isEmpty || isWindow else { return }
        context.clip(to: part)
        if isWindow {
            // The place of the window without what was in front of it, dark like everything around.
            MarkPainter.picture(screen.image, in: CGRect(origin: .zero, size: screen.frame.size), of: context)
            context.setFillColor(CGColor(gray: 0, alpha: 0.42))
            context.fill(part)
        }
        let whole = Area.snapped(part.insetBy(dx: -1, dy: -1), scale: source.scale).intersection(source.frame)
        if let piece = source.crop(whole) { MarkPainter.picture(piece, in: whole, of: context) }
        let pixels = window?.backingScaleFactor ?? 2
        for mark in all where mark.reach.intersects(part) { MarkPainter.draw(mark, in: context, source: source, pixels: pixels) }
    }
    private var isWindow = false

    func render() -> CGImage? { area.flatMap { MarkPainter.render($0, marks: model.drawing.marks, source: source) } }

    // MARK: Choosing

    func choose(_ wanted: CGRect, window: FrozenScreen.Window? = nil) {
        let limits = place ?? bounds
        area = Area.snapped(wanted.intersection(limits), scale: source.scale)
        hover = nil
        model.phase = .editing
        loupe.isHidden = true
        bar?.isHidden = true
        updateShade()
        updateLabel()
        updateTools()
        paper.needsDisplay = true
        session?.chosen(on: self, window: window)
    }
    /// The picture of a window alone has arrived. Whoever has changed the area meanwhile wants the screen.
    func use(_ image: CGImage, of window: FrozenScreen.Window) {
        guard model.phase == .editing, let area, abs(area.width - window.frame.width) < 1, abs(area.height - window.frame.height) < 1,
              abs(CGFloat(image.width) / window.frame.width - source.scale) < 0.1 else { return }
        source = MarkPainter.Source(image: image, frame: area)
        isWindow = true
        paper.needsDisplay = true
    }
    private func useScreen() {
        guard isWindow else { return }
        isWindow = false
        source = MarkPainter.Source(image: screen.image, frame: CGRect(origin: .zero, size: screen.frame.size))
    }
    private func startOver() {
        useScreen()
        area = nil
        model.phase = .choosing
        model.pick(nil)
        updateTools()
        updateShade()
        updateLabel()
    }

    func moved(to point: CGPoint) {
        // Windows count from below.
        mouse = convert(point, from: nil)
        if model.phase == .choosing, drag == nil {
            let covered = bar.map { !$0.isHidden && $0.frame.insetBy(dx: 20, dy: 0).contains(mouse) } ?? false
            let next = covered || model.reads ? nil : screen.windows.first { $0.frame.contains(mouse) }
            if next != hover {
                hover = next
                updateShade()
            }
            updateLabel()
            loupe.isHidden = covered
        }
        loupe.look(at: mouse, in: bounds)
        cursor(at: mouse).set()
    }

    private func cursor(at point: CGPoint) -> NSCursor {
        if [tools, bar].contains(where: { $0.map { !$0.isHidden && $0.frame.contains(point) && $0.hitTest(point) != nil } ?? false }) { return .arrow }
        guard model.phase == .editing, let area else { return .crosshair }
        if let editor, editor.frame.contains(point) { return .iBeam }
        if let grip = Grip.at(point, on: area) {
            switch grip {
            case .left, .right: return .resizeLeftRight
            case .top, .bottom: return .resizeUpDown
            default: if #available(macOS 15, *) { return .frameResize(position: grip.corner, directions: .all) } else { return .crosshair }
            }
        }
        guard area.contains(point) else { return .crosshair }
        guard let tool = model.tool else { return model.drawing.mark(at: point) == nil ? .openHand : .pointingHand }
        return tool == .text ? .iBeam : .crosshair
    }
    override func cursorUpdate(with event: NSEvent) { cursor(at: mouse).set() }
    override func mouseMoved(with event: NSEvent) {
        // The display under the mouse gets the keys.
        if window?.isKeyWindow == false, model.phase == .choosing { window?.makeKey() }
        moved(to: event.locationInWindow)
    }
    override func mouseEntered(with event: NSEvent) {}
    override func mouseExited(with event: NSEvent) {}

    // MARK: The mouse

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        mouse = point
        // The click that ends typing does nothing else.
        if editor != nil { endTyping(); return }
        switch model.phase {
        case .leaving: return
        case .choosing: drag = .area(point)
        case .editing:
            guard let area else { return }
            if let grip = Grip.at(point, on: area) { drag = .grip(grip, area) } else if area.contains(point) { press(point, event) } else if model.drawing.marks.isEmpty, place == nil {
                startOver()
                drag = .area(point)
            }
        }
    }

    private func press(_ point: CGPoint, _ event: NSEvent) {
        let found = model.drawing.mark(at: point)
        guard let tool = model.tool else {
            if let found {
                if event.clickCount == 2, found.kind == .text { return type(found) }
                model.selected = found.id
                drag = .shift(found, point)
            } else if event.clickCount == 2 { model.act(.done) } else {
                model.selected = nil
                if let area { drag = .move(point, area) }
            }
            return
        }
        if tool == .text {
            if let found, found.kind == .text { return type(found) }
            var mark = Mark(kind: .text, points: [point], ink: model.ink, size: model.size)
            mark.points[0].y -= mark.font.ascender * 0.7
            return type(mark)
        }
        var mark = Mark(kind: tool, points: tool == .number || tool == .pen || tool == .marker ? [point] : [point, point], ink: model.currentInk, size: model.size)
        if tool == .number { mark.number = model.drawing.nextNumber }
        draft = mark
        drag = .draw(mark)
        paper.setNeedsDisplay(mark.reach)
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil), limits = place ?? bounds, held = event.modifierFlags
        mouse = point
        switch drag {
        case .area(let start):
            guard area != nil || hypot(point.x - start.x, point.y - start.y) > 4 else { return }
            hover = nil
            bar?.isHidden = true
            loupe.isHidden = false
            area = Area.snapped(Area.between(start, point, square: held.contains(.shift), in: limits), scale: source.scale)
            loupe.look(at: point, in: bounds)
            updateShade()
            updateLabel()
        case .grip(let grip, let old):
            change(to: grip.pull(old, to: point, in: limits))
        case .move(let start, let old):
            change(to: Area.moved(old, by: CGSize(width: point.x - start.x, height: point.y - start.y), in: limits))
        case .draw(var mark):
            let old = mark.reach, first = mark.points[0]
            switch mark.kind {
            case .number: mark.points = [point]
            case .pen, .marker:
                if held.contains(.shift) { mark.points = [first, point] } else if let last = mark.points.last, hypot(last.x - point.x, last.y - point.y) >= 1.5 { mark.points.append(point) }
            case .box, .oval, .blur:
                let box = Area.between(first, point, square: held.contains(.shift), in: .infinite)
                mark.points[1] = CGPoint(x: point.x < first.x ? box.minX : box.maxX, y: point.y < first.y ? box.minY : box.maxY)
            default: mark.points[1] = held.contains(.shift) ? Self.straight(first, point) : point
            }
            draft = mark
            drag = .draw(mark)
            paper.setNeedsDisplay(old.union(mark.reach))
        case .shift(let mark, let start):
            let old = draft?.reach ?? mark.reach, moved = mark.moved(by: CGSize(width: point.x - start.x, height: point.y - start.y))
            draft = moved
            paper.setNeedsDisplay(old.union(moved.reach))
            chosenMark.path = nil
        case nil: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { drag = nil; draft = nil; cursor(at: mouse).set() }
        switch drag {
        case .area:
            if let area, area.width >= 3, area.height >= 3 { return choose(area) }
            area = nil
            if let window = screen.windows.first(where: { $0.frame.contains(mouse) }), !model.reads {
                choose(window.frame, window: window)
            } else if !model.reads { choose(bounds) }
        case .grip, .move: updateTools()
        case .draw(let mark):
            model.drawing.add(mark)
            paper.setNeedsDisplay(mark.reach)
        case .shift: if let draft { model.drawing.replace(draft) }
        case nil: break
        }
    }

    /// One click back, like in ShareX.
    override func rightMouseDown(with event: NSEvent) {
        if editor != nil { endTyping() } else if model.phase == .editing, place == nil, model.drawing.marks.isEmpty { startOver(); moved(to: event.locationInWindow) } else if model.phase == .choosing { model.act(.cancel) }
    }

    private func change(to next: CGRect) {
        let old = area
        useScreen()
        area = Area.snapped(next, scale: source.scale)
        updateShade()
        updateLabel()
        updateTools()
        if !model.drawing.marks.isEmpty || old == nil { paper.needsDisplay = true }
    }

    /// Level, upright or exactly in between.
    static func straight(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        let length = hypot(b.x - a.x, b.y - a.y), step = CGFloat.pi / 4, angle = (atan2(b.y - a.y, b.x - a.x) / step).rounded() * step
        return CGPoint(x: a.x + cos(angle) * length, y: a.y + sin(angle) * length)
    }

    // MARK: Words

    private func type(_ mark: Mark) {
        typed = mark
        let editor = NSTextView(frame: .zero)
        editor.isRichText = false
        editor.drawsBackground = false
        editor.allowsUndo = true
        editor.delegate = self
        editor.textContainerInset = .zero
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.size = CGSize(width: 4000, height: 4000)
        editor.isHorizontallyResizable = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.string = mark.text
        self.editor = editor
        addSubview(editor, positioned: .above, relativeTo: front)
        restyle(mark.ink, mark.size)
        window?.makeFirstResponder(editor)
        paper.needsDisplay = true
    }
    private func restyle(_ ink: Ink, _ size: Mark.Size) {
        guard let editor, var mark = typed else { return }
        (mark.ink, mark.size) = (ink, size)
        typed = mark
        editor.font = mark.font
        editor.textColor = ink.color
        editor.insertionPointColor = ink.color
        fitEditor()
    }
    private func fitEditor() {
        guard let editor, var mark = typed else { return }
        mark.text = editor.string
        let size = MarkPainter.words(mark).size()
        editor.frame = CGRect(x: mark.points[0].x, y: mark.points[0].y, width: max(size.width, 12) + 24, height: size.height)
        // Dark letters on a dark ground would be typed blindly.
        editor.shadow = { let glow = NSShadow(); glow.shadowBlurRadius = 3; glow.shadowColor = mark.ink.contrast; return glow }()
    }
    func textDidChange(_ notification: Notification) { fitEditor() }
    func textView(_ view: NSTextView, doCommandBy command: Selector) -> Bool {
        guard command == #selector(NSResponder.cancelOperation(_:)) else { return false }
        endTyping()
        return true
    }
    func endTyping() {
        guard let editor, var mark = typed else { return }
        mark.text = editor.string.trimmingCharacters(in: .newlines)
        self.editor = nil
        typed = nil
        editor.removeFromSuperview()
        window?.makeFirstResponder(self)
        if model.drawing.marks.contains(where: { $0.id == mark.id }) { model.drawing.replace(mark) } else { model.drawing.add(mark) }
        paper.needsDisplay = true
    }

    // MARK: The keyboard

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard model.phase != .leaving, event.type == .keyDown, event.modifierFlags.contains(.command) else { return false }
        // The menu of Notchly isn't there while another app is active, so the text gets its shortcuts here.
        if let editor {
            switch KeyCombo.letter(event.keyCode) {
            case "A": editor.selectAll(nil)
            case "C": editor.copy(nil)
            case "X": editor.cut(nil)
            case "V": editor.pasteAsPlainText(nil)
            case "Z": event.modifierFlags.contains(.shift) ? editor.undoManager?.redo() : editor.undoManager?.undo()
            default: return false
            }
            return true
        }
        switch KeyCombo.letter(event.keyCode) {
        case "Z": event.modifierFlags.contains(.shift) ? model.redo() : model.undo()
        case "Y": model.redo()
        case "C": if model.phase == .editing { model.act(.done) }
        case "S": if model.phase == .editing, !event.modifierFlags.contains(.shift) { model.act(.save) }
        case "A": if model.phase == .choosing { model.act(.whole) }
        default: return false
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        let far: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 53:
            if model.selected != nil || model.tool != nil { model.pick(nil) } else { model.act(.cancel) }
        case 36, 76: model.phase == .editing ? model.act(.done) : model.act(.whole)
        case 49: if model.phase == .choosing { model.act(.whole) }
        case 51, 117:
            if let id = model.selected { model.selected = nil; model.drawing.remove(id) } else { model.undo() }
        case 123: nudge(-far, 0)
        case 124: nudge(far, 0)
        case 125: nudge(0, far)
        case 126: nudge(0, -far)
        case 48:
            // Through the colors.
            let inks = Ink.allCases, place = inks.firstIndex(of: model.currentInk) ?? 0
            model.currentInk = inks[(place + (event.modifierFlags.contains(.shift) ? inks.count - 1 : 1)) % inks.count]
        default:
            guard let letter = KeyCombo.letter(event.keyCode), event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return }
            key(letter)
        }
    }

    private func key(_ letter: String) {
        if model.phase == .choosing {
            if letter == "C", let color = loupe.color { session?.picked(color: color) }
            if letter == "T" { model.reads.toggle(); moved(to: convert(mouse, to: nil)) }
            return
        }
        switch letter {
        case "V", "M": model.pick(nil)
        case "[": model.size = Mark.Size(rawValue: model.size.rawValue - 1) ?? model.size
        case "]": model.size = Mark.Size(rawValue: model.size.rawValue + 1) ?? model.size
        default: if let tool = Mark.Kind.allCases.first(where: { $0.key == letter }) { model.pick(model.tool == tool ? nil : tool) }
        }
    }

    private func nudge(_ x: CGFloat, _ y: CGFloat) {
        guard model.phase == .editing, let area else { return }
        if let mark = model.drawing.marks.first(where: { $0.id == model.selected }) { model.drawing.replace(mark.moved(by: CGSize(width: x, height: y))) } else {
            change(to: Area.moved(area, by: CGSize(width: x, height: y), in: place ?? bounds))
        }
    }

    // MARK: Into the notch

    func fly(_ image: CGImage, gone: @escaping () -> Void) {
        guard let area else { return gone() }
        let card = CALayer()
        card.contents = image
        card.contentsGravity = .resizeAspectFill
        card.masksToBounds = true
        card.frame = area
        let host = LayerView(frame: bounds)
        addSubview(host)
        host.layer?.addSublayer(card)
        for part in [bar, tools, label, loupe, front, paper] as [NSView?] { part?.isHidden = true }
        picture.isHidden = true
        fade(shade, to: 0, 0.26)
        let scale = min(1, 96 / max(area.width, area.height)), end = CGPoint(x: bounds.midX, y: max(8, screen.camera.height * 0.6))
        func animate(_ key: String, _ from: Any, _ to: Any, _ seconds: Double, delay: Double = 0, _ curve: CAMediaTimingFunction) {
            let move = CABasicAnimation(keyPath: key)
            (move.fromValue, move.toValue, move.duration, move.timingFunction) = (from, to, seconds, curve)
            move.beginTime = CACurrentMediaTime() + delay
            move.fillMode = .both
            move.isRemovedOnCompletion = false
            card.add(move, forKey: key)
        }
        let pull = CAMediaTimingFunction(controlPoints: 0.55, 0, 0.25, 1)
        animate("position", CGPoint(x: area.midX, y: area.midY), end, 0.42, pull)
        animate("transform.scale", 1, scale, 0.42, pull)
        animate("cornerRadius", 0, 12 / scale, 0.3, pull)
        animate("opacity", 1, 0, 0.12, delay: 0.32, CAMediaTimingFunction(name: .easeIn))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.46, execute: DispatchWorkItem(block: gone))
    }
}

/// Layers that count from the upper left corner, like everything else here. The mouse goes through it.
private final class LayerView: NSView {
    override var isFlipped: Bool { true }
    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Where the marks are drawn. Only what has changed is drawn again.
private final class PaperView: NSView {
    var draw: (CGRect, CGContext) -> Void = { _, _ in }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirty: NSRect) { if let context = NSGraphicsContext.current?.cgContext { draw(dirty, context) } }
}

/// How big the area is, in pixels of the picture.
private final class SizeLabel: NSView {
    private let text = NSTextField(labelWithString: "")
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = CGColor(gray: 0, alpha: 0.72)
        layer?.cornerRadius = 11
        text.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        text.textColor = .white
        addSubview(text)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    func show(_ words: String) {
        text.stringValue = words
        text.sizeToFit()
        setFrameSize(CGSize(width: text.frame.width + 18, height: 22))
        text.setFrameOrigin(CGPoint(x: 9, y: (22 - text.frame.height) / 2))
    }
}

/// A round piece of the picture, so big that every pixel can be seen, with the color in the middle.
private final class LoupeView: NSView {
    private static let side: CGFloat = 126, across = 17
    private let image: CGImage, scale: CGFloat
    private let lens = CALayer(), glass = CALayer(), grid = CAShapeLayer(), middle = CAShapeLayer(), rim = CAShapeLayer()
    private let label = SizeLabel()
    private(set) var color: String?

    init(image: CGImage, scale: CGFloat) {
        (self.image, self.scale) = (image, scale)
        let side = Self.side
        super.init(frame: CGRect(x: 0, y: 0, width: side, height: side + 30))
        wantsLayer = true
        let circle = CGRect(x: 0, y: 30, width: side, height: side), cell = side / CGFloat(Self.across)
        lens.frame = circle
        lens.cornerRadius = side / 2
        lens.masksToBounds = true
        lens.backgroundColor = .black
        glass.frame = lens.bounds
        glass.contents = image
        glass.magnificationFilter = .nearest
        let lines = CGMutablePath()
        for i in 1 ..< Self.across {
            lines.addRect(CGRect(x: CGFloat(i) * cell - 0.25, y: 0, width: 0.5, height: side))
            lines.addRect(CGRect(x: 0, y: CGFloat(i) * cell - 0.25, width: side, height: 0.5))
        }
        grid.path = lines
        grid.fillColor = CGColor(gray: 0.5, alpha: 0.22)
        let half = CGFloat(Self.across / 2) * cell
        middle.path = CGPath(rect: CGRect(x: half, y: half, width: cell, height: cell), transform: nil)
        middle.fillColor = nil
        middle.strokeColor = .white
        middle.lineWidth = 1.5
        middle.shadowOpacity = 0.8
        middle.shadowRadius = 1
        middle.shadowOffset = .zero
        rim.path = CGPath(ellipseIn: circle.insetBy(dx: 1, dy: 1), transform: nil)
        rim.fillColor = nil
        rim.strokeColor = CGColor(srgbRed: 185 / 255, green: 162 / 255, blue: 1, alpha: 1)
        rim.lineWidth = 2
        for part in [glass, grid, middle] { lens.addSublayer(part) }
        layer?.addSublayer(lens)
        layer?.addSublayer(rim)
        addSubview(label)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Stands beside the mouse, on the side where there is room.
    func look(at point: CGPoint, in bounds: CGRect) {
        guard !isHidden else { return }
        let gap: CGFloat = 22
        setFrameOrigin(CGPoint(x: point.x + gap + frame.width > bounds.width ? point.x - gap - frame.width : point.x + gap,
                               y: point.y + gap + frame.height > bounds.height ? point.y - gap - frame.height : point.y + gap))
        let x = Int(min(max(point.x * scale, 0), CGFloat(image.width - 1))), y = Int(min(max(point.y * scale, 0), CGFloat(image.height - 1)))
        let across = CGFloat(Self.across), half = CGFloat(Self.across / 2)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // The layer counts from below, the picture from above.
        glass.contentsRect = CGRect(x: (CGFloat(x) - half) / CGFloat(image.width), y: 1 - (CGFloat(y) + half + 1) / CGFloat(image.height),
                                    width: across / CGFloat(image.width), height: across / CGFloat(image.height))
        CATransaction.commit()
        color = Self.hex(image, x, y)
        label.show((color ?? "") + "  ·  " + tr("C копіює", "C copies"))
        label.setFrameOrigin(CGPoint(x: (frame.width - label.frame.width) / 2, y: 0))
    }

    static func hex(_ image: CGImage, _ x: Int, _ y: Int) -> String? {
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let dot = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(dot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return String(format: "#%02X%02X%02X", pixel[0], pixel[1], pixel[2])
    }
}

private extension Grip {
    @available(macOS 15, *) var corner: NSCursor.FrameResizePosition {
        switch self {
        case .topLeft: .topLeft
        case .topRight: .topRight
        case .bottomRight: .bottomRight
        case .bottomLeft: .bottomLeft
        case .top: .top
        case .bottom: .bottom
        case .left: .left
        case .right: .right
        }
    }
}
