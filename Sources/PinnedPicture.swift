import AppKit
import SwiftUI

/// Pictures that people have put above their windows.
@MainActor
final class Pins {
    private var pins: [PinnedPicture] = []
    var copy: (CGImage) -> Void = { _ in }
    var windowNumbers:Set<CGWindowID> { Set(pins.filter(\.isVisible).map { CGWindowID(max(0,$0.windowNumber)) }) }

    func add(_ image: CGImage, frame: CGRect) {
        let pin = PinnedPicture(image, frame: frame)
        pin.copied = { [weak self] in self?.copy(image) }
        pin.closed = { [weak self, weak pin] in self?.pins.removeAll { $0 === pin } }
        pin.closeAll = { [weak self] in
            self?.pins.forEach { $0.orderOut(nil) }
            self?.pins = []
        }
        pins.append(pin)
        pin.orderFrontRegardless()
    }
}

/// A picture that stays above all windows. It moves with the mouse and grows with the wheel.
final class PinnedPicture: NSPanel {
    var copied: () -> Void = {}, closed: () -> Void = {}, closeAll: () -> Void = {}
    private let ratio: CGFloat

    init(_ image: CGImage, frame: CGRect) {
        ratio = CGFloat(image.height) / CGFloat(image.width)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        animationBehavior = .utilityWindow
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSHostingView(rootView: PinnedView(image: image, copy: { [weak self] in self?.copied() }, close: { [weak self] in self?.leave() }))
        view.sizingOptions = []
        contentView = view
    }
    override var canBecomeKey: Bool { true }
    private func leave() { orderOut(nil); closed() }

    override func scrollWheel(with event: NSEvent) {
        let step = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 1.6 : event.scrollingDeltaY * 14
        let width = min(max(frame.width + step, 90), (screen?.frame.width ?? 1600) * 1.2), size = CGSize(width: width, height: width * ratio)
        setFrame(CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height), display: true)
    }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { leave() } else { super.keyDown(with: event) } }
    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        for (title, action) in [(tr("Скопіювати", "Copy"), #selector(copyPicture)), (tr("Закрити", "Close"), #selector(closePicture)), (tr("Закрити всі", "Close all"), #selector(closePictures))] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        if let contentView { NSMenu.popUpContextMenu(menu, with: event, for: contentView) }
    }
    @objc private func copyPicture() { copied() }
    @objc private func closePicture() { leave() }
    @objc private func closePictures() { closeAll() }
}

private struct PinnedView: View {
    let image: CGImage
    let copy: () -> Void, close: () -> Void
    @State private var hovered = false
    @State private var done = false

    var body: some View {
        Image(decorative: image, scale: 2).resizable().interpolation(.high)
            .clipShape(.rect(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.28), lineWidth: 1))
            .overlay(alignment: .topTrailing) {
                if hovered {
                    HStack(spacing: 2) {
                        button(done ? "checkmark" : "doc.on.doc", tr("Скопіювати", "Copy")) { copy(); done = true }
                        button("xmark", tr("Закрити", "Close"), act: close)
                    }
                    .padding(3).background(.black.opacity(0.78), in: Capsule()).padding(7).transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.14), value: hovered)
            .onHover { hovered = $0; if !$0 { done = false } }
            .help(tr("Тягни, щоб пересунути. Коліщатко змінює розмір.", "Drag to move. The wheel changes its size."))
    }
    private func button(_ symbol: String, _ title: String, act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol).font(.system(size: 10.5, weight: .bold)).foregroundStyle(.white).frame(width: 26, height: 22).contentShape(Rectangle()) }
            .buttonStyle(SoftAction()).accessibilityLabel(title)
    }
}
