import SwiftUI

extension Mark.Kind {
    /// The same letters as in ShareX, on the keys of a Latin keyboard.
    var key: String {
        switch self {
        case .arrow: "A"
        case .line: "L"
        case .box: "R"
        case .oval: "E"
        case .pen: "P"
        case .marker: "H"
        case .text: "T"
        case .number: "N"
        case .blur: "B"
        }
    }
    var symbol: String {
        switch self {
        case .arrow: "arrow.up.right"
        case .line: "line.diagonal"
        case .box: "rectangle"
        case .oval: "circle"
        case .pen: "scribble.variable"
        case .marker: "highlighter"
        case .text: "textformat"
        case .number: "1.circle.fill"
        case .blur: "mosaic.fill"
        }
    }
    var title: String {
        switch self {
        case .arrow: tr("Стрілка", "Arrow")
        case .line: tr("Лінія", "Line")
        case .box: tr("Рамка", "Rectangle")
        case .oval: tr("Овал", "Oval")
        case .pen: tr("Олівець", "Pencil")
        case .marker: tr("Маркер", "Highlighter")
        case .text: tr("Текст", "Text")
        case .number: tr("Кроки 1, 2, 3", "Steps 1, 2, 3")
        case .blur: tr("Сховати деталі", "Hide details")
        }
    }
}

/// Black glass like the menu below the panel. A picture of the screen can be white, so there is more black in it.
private struct ToolGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var plain
    func body(content: Content) -> some View {
        let glass = LiquidGlass.available && !plain
        content.background(Capsule().fill(.black.opacity(glass ? 0.68 : 0.94)))
            .modifier(ClearGlass(on: glass))
            .overlay(Capsule().strokeBorder(.white.opacity(glass ? 0.10 : 0.16), lineWidth: 0.8))
    }
    private struct ClearGlass: ViewModifier {
        let on: Bool
        func body(content: Content) -> some View { if on { content.liquidGlass(in: Capsule(), clear: true) } else { content } }
    }
}

/// Tells where a piece of the tools is, because only there the clicks belong to it.
private struct ToolPlace: ViewModifier {
    let model: CaptureModel, name: String
    func body(content: Content) -> some View {
        content.background {
            GeometryReader { place in
                let frame = place.frame(in: .named("tools"))
                Color.clear.onAppear { model.toolFrames[name] = frame }.onChange(of: frame) { _, new in model.toolFrames[name] = new }
                    .onDisappear { model.toolFrames[name] = nil }
            }
        }
    }
}

/// Holds the tools. SwiftUI takes every click in its frame, but beside the tools people want to draw.
final class ToolsHost: NSHostingView<CaptureTools> {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let place = convert(point, from: superview)
        return rootView.model.toolFrames.values.contains { $0.contains(place) } ? super.hitTest(point) : nil
    }
}

/// Everything for drawing, in one row beside the chosen area. The colors come together with a tool.
struct CaptureTools: View {
    static let size = CGSize(width: 700, height: 84)
    @ObservedObject var model: CaptureModel
    let above: Bool
    let still: Bool
    @State private var hint: String?
    @State private var shown = false
    @Namespace private var space

    var body: some View {
        VStack(spacing: 7) {
            if above { second; tools } else { tools; second }
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: above ? .bottom : .top)
        .coordinateSpace(name: "tools")
        .foregroundStyle(.white).environment(\.colorScheme, .dark)
        .scaleEffect(shown || still ? 1 : 0.92, anchor: above ? .bottom : .top).opacity(shown || still ? 1 : 0)
        .animation(still ? nil : Motion.page, value: model.tool)
        .animation(still ? nil : .easeOut(duration: 0.12), value: hint)
        .onAppear { withAnimation(still ? nil : .spring(response: 0.3, dampingFraction: 0.8)) { shown = true } }
    }

    private var tools: some View {
        HStack(spacing: 1) {
            button("cursorarrow", tr("Пересунути", "Move"), "V", on: model.tool == nil) { model.pick(nil) }
            ForEach(Mark.Kind.allCases, id: \.self) { kind in
                button(kind.symbol, kind.title, kind.key, on: model.tool == kind) { model.pick(model.tool == kind ? nil : kind) }
            }
            line
            button("arrow.uturn.backward", tr("Скасувати", "Undo"), "⌘Z", enabled: model.drawing.canUndo) { model.undo() }
            button("arrow.uturn.forward", tr("Повторити", "Redo"), "⇧⌘Z", enabled: model.drawing.canRedo) { model.redo() }
            line
            button("text.viewfinder", tr("Скопіювати текст зі знімка", "Copy the text in it"), "") { model.act(.words) }
            button("pin.fill", tr("Закріпити поверх вікон", "Pin above all windows"), "") { model.act(.pin) }
            button("square.and.arrow.down", tr("Зберегти як…", "Save as…"), "⌘S") { model.act(.save) }
            button("xmark", tr("Закрити", "Close"), "esc") { model.act(.cancel) }
            Button { model.act(.done) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark").font(.system(size: 11.5, weight: .bold))
                    Text(tr("Готово", "Done")).font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundStyle(.black).padding(.horizontal, 13).frame(height: 29).background(.white, in: Capsule()).contentShape(Capsule())
            }
            .buttonStyle(SoftAction()).padding(.leading, 5)
            .onHover { hint = $0 ? tr("Скопіювати й зберегти  ↩", "Copy and save  ↩") : nil }
        }
        .padding(4).modifier(ToolGlass()).fixedSize().modifier(ToolPlace(model: model, name: "tools"))
    }

    /// Colors and sizes for the tool, or what the button under the mouse does.
    private var second: some View {
        HStack(spacing: 7) {
            if model.tool != nil || model.selected != nil {
                HStack(spacing: 3) {
                    if model.tool != .blur {
                        ForEach(Ink.allCases, id: \.self) { ink in dot(ink) }
                        line
                    }
                    ForEach(Mark.Size.allCases, id: \.self) { size in
                        Button { model.size = size } label: {
                            Circle().fill(.white.opacity(model.size == size ? 1 : 0.5)).frame(width: 6 + CGFloat(size.rawValue) * 4)
                                .frame(width: 25, height: 24)
                                .background(.white.opacity(model.size == size ? 0.2 : 0), in: Capsule()).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel([tr("Тонко", "Thin"), tr("Звично", "Medium"), tr("Товсто", "Thick")][size.rawValue])
                            .accessibilityAddTraits(model.size == size ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 6).padding(.vertical, 3).modifier(ToolGlass()).modifier(ToolPlace(model: model, name: "colors")).transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
            if let hint {
                Text(verbatim: hint).font(.system(size: 11.5, weight: .semibold)).padding(.horizontal, 11).frame(height: 24)
                    .background(.black.opacity(0.78), in: Capsule()).transition(.opacity)
            }
        }.frame(height: 30)
    }

    private func dot(_ ink: Ink) -> some View {
        let on = model.currentInk == ink
        return Button { model.currentInk = ink } label: {
            Circle().fill(Color(nsColor: ink.color)).overlay(Circle().strokeBorder(.white.opacity(ink == .black ? 0.55 : 0.22), lineWidth: 1))
                .frame(width: 14, height: 14).padding(4)
                .overlay(Circle().strokeBorder(.white, lineWidth: on ? 1.8 : 0)).frame(width: 24, height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(ink.title).accessibilityAddTraits(on ? .isSelected : [])
    }

    private var line: some View { Capsule().fill(.white.opacity(0.18)).frame(width: 1, height: 17).padding(.horizontal, 5) }

    private func button(_ symbol: String, _ title: String, _ key: String, on: Bool = false, enabled: Bool = true, act: @escaping () -> Void) -> some View {
        let words = key.isEmpty ? title : title + "  " + key
        return Button(action: act) {
            Image(systemName: symbol).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(on ? .black : .white)
                .frame(width: 32, height: 29)
                .background {
                    if on { Capsule().fill(obLilac).matchedGeometryEffect(id: "tool", in: space) } else if hint == words && enabled { Capsule().fill(.white.opacity(0.14)) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.36)
        .onHover { over in if over { hint = words } else if hint == words { hint = nil } }
        .accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }
}

extension Ink {
    var title: String {
        switch self {
        case .red: tr("Червоний", "Red")
        case .amber: tr("Жовтий", "Yellow")
        case .green: tr("Зелений", "Green")
        case .blue: tr("Синій", "Blue")
        case .lilac: tr("Бузковий", "Lilac")
        case .white: tr("Білий", "White")
        case .black: tr("Чорний", "Black")
        }
    }
}

/// The notch gets wider and says what to do. It goes back as soon as somebody begins to choose.
struct CaptureBar: View {
    static let size = CGSize(width: 520, height: 47)
    @ObservedObject var model: CaptureModel
    let camera: CGSize
    let still: Bool
    @State private var open = false

    var body: some View {
        let shown = open || still
        ZStack(alignment: .top) {
            Color.black
            HStack(spacing: 7) {
                if model.command != nil {
                    StudioSelectButtons(model:model)
                } else {
                Image(systemName: model.reads ? "text.viewfinder" : "viewfinder").font(.system(size: 15, weight: .semibold)).foregroundStyle(obLilac)
                Text(model.reads ? tr("Виділи текст на екрані", "Select text on the screen") : tr("Виділи область або клацни вікно", "Drag an area or click a window"))
                    .font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize()
                Spacer(minLength: 4)
                button(tr("Екран", "Screen"), "␣", on: false) { model.act(.whole) }
                button(tr("Текст", "Text"), "T", on: model.reads) { model.reads.toggle() }
                button(nil, "esc", on: false) { model.act(.cancel) }
                }
            }
            .padding(.horizontal, 27).frame(width: Self.size.width, height: 38).padding(.top, camera.height)
            .opacity(shown ? 1 : 0)
        }
        .frame(width: shown ? Self.size.width : max(camera.width + 20, 160), height: camera.height + (shown ? Self.size.height : 0), alignment: .top)
        .clipShape(Island(radius: 21))
        .frame(width: Self.size.width, height: camera.height + Self.size.height, alignment: .top)
        .foregroundStyle(.white).environment(\.colorScheme, .dark)
        .onAppear { withAnimation(still ? nil : Motion.opening) { open = true } }
    }

    private func button(_ title: String?, _ key: String, on: Bool, act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 6) {
                if let title { Text(title) }
                Text(verbatim: key).foregroundStyle(on ? .black.opacity(0.6) : obLilac)
            }
            .font(.system(size: 12, weight: .semibold)).foregroundStyle(on ? .black : .white)
            .padding(.horizontal, 11).frame(height: 25).background(on ? AnyShapeStyle(obLilac) : AnyShapeStyle(.white.opacity(0.13)), in: Capsule()).contentShape(Capsule())
        }.buttonStyle(SoftAction()).accessibilityLabel(title ?? tr("Закрити", "Close"))
    }
}
