import SwiftUI

enum PreviewField {
    case size, corner, opacity, shade, width, opening, closing, photo

    var step: Double { self == .opening || self == .closing ? 10 : 1 }

    var title: String {
        switch self {
        case .size: tr("Розмір чолки", "Notch size")
        case .corner: tr("Заокруглення кутів", "Corner radius")
        case .opacity: tr("Непрозорість", "Opacity")
        case .shade: tr("Затемнення скла", "Glass shade")
        case .width: tr("Ширина з кожного боку", "Width on each side")
        case .opening: tr("Затримка відкриття", "Open delay")
        case .closing: tr("Затримка згортання", "Collapse delay")
        case .photo: tr("Положення фото", "Photo position")
        }
    }

    var symbol: String {
        switch self {
        case .size: "arrow.left.and.right"
        case .corner: "rectangle.roundedbottom"
        case .opacity, .shade: "circle.lefthalf.filled"
        case .width: "arrow.left.and.right"
        case .opening, .closing: "timer"
        case .photo: "photo"
        }
    }

    var key: WritableKeyPath<PanelOptions, Double> {
        switch self {
        case .size: \.appearance.percent
        case .corner: \.appearance.corner
        case .opacity: \.appearance.opacity
        case .shade: \.appearance.shade
        case .width: \.compact.side
        case .opening: \.behavior.openMS
        case .closing: \.behavior.closeMS
        case .photo: \.home.photoPosition
        }
    }

    var range: ClosedRange<Double> {
        switch self {
        case .size: PanelOptions.Appearance.sizes
        case .corner: PanelOptions.Appearance.radii
        case .opacity: PanelOptions.Appearance.opacities
        case .shade: PanelOptions.Appearance.shades
        case .width: PanelOptions.Compact.widths
        case .opening: PanelOptions.Behavior.opening
        case .closing: PanelOptions.Behavior.closing
        case .photo: PanelOptions.Home.positions
        }
    }

    func label(_ value: Double) -> String {
        let number = String(Int(value.rounded()))
        switch self {
        case .opening, .closing: return number + tr(" мс", " ms")
        case .size, .opacity, .shade, .photo: return number + "%"
        default: return number + " pt"
        }
    }
}

struct PreviewEdit: Equatable {
    let field: PreviewField
    let held: Bool
    let value: Double
}

// Drive the preview directly from pointer positions, including moves before mouse-up.
struct LiveSlider: View {
    let field: PreviewField
    @Binding var value: Double
    @Binding var edit: PreviewEdit?
    @State private var held = false
    @FocusState private var focused: Bool

    private func update(_ newValue: Double, holding: Bool) {
        let next = min(field.range.upperBound, max(field.range.lowerBound, (newValue / field.step).rounded() * field.step))
        if next != value { value = next }
        let nextEdit = PreviewEdit(field: field, held: holding, value: next)
        if edit != nextEdit { edit = nextEdit }
    }

    var body: some View {
        GeometryReader { geo in
            let track = SliderTrack(width: geo.size.width, range: field.range)
            let x = track.position(for: value)
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.14)).frame(height: 6)
                Capsule().fill(settingsAccent).frame(width: x, height: 6)
                Capsule().fill(.white)
                    .frame(width: 20, height: 16)
                    .overlay {
                        if focused && !held {
                            Capsule().stroke(settingsAccent.opacity(0.85), lineWidth: 1.5).padding(-3)
                        }
                    }
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    .scaleEffect(held ? 1.12 : 1)
                    .offset(x: x - 10)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .overlay {
                SliderInput { x, pressed in
                    if pressed && !held { focused = true }
                    held = pressed
                    update(track.value(at: x), holding: pressed)
                }
            }
        }
        .frame(minWidth: 110, idealWidth: 230, maxWidth: 290)
        .frame(height: 26)
        .focusable().focused($focused).focusEffectDisabled()
        .onMoveCommand { direction in
            update(value + (direction == .right || direction == .up ? field.step : -field.step), holding: false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(field.title)
        .accessibilityValue(field.label(value))
        .accessibilityAdjustableAction { direction in
            update(value + (direction == .increment ? field.step : -field.step), holding: false)
        }
    }
}

// AppKit routes a drag to the view that received mouseDown even outside its bounds.
// Keep this local to the slider so neither the scroll view nor the window can claim it.
private struct SliderInput: NSViewRepresentable {
    let onMove: (CGFloat, Bool) -> Void

    func makeNSView(context: Context) -> TrackView {
        let view = TrackView()
        view.onMove = onMove
        return view
    }

    func updateNSView(_ nsView: TrackView, context: Context) { nsView.onMove = onMove }

    final class TrackView: NSView {
        var onMove: (CGFloat, Bool) -> Void = { _, _ in }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { move(event, pressed: true) }
        override func mouseDragged(with event: NSEvent) { move(event, pressed: true) }
        override func mouseUp(with event: NSEvent) { move(event, pressed: false) }

        private func move(_ event: NSEvent, pressed: Bool) {
            onMove(convert(event.locationInWindow, from: nil).x, pressed)
        }
    }
}
