import AppKit
import SwiftUI

/// Pictures that people have put above their windows.
@MainActor
final class Pins {
    private var pins: [PinnedPicture] = []
    var copy: (CGImage) -> Void = { _ in }
    var edit:(CGImage)->Void = { _ in }
    var save:(CGImage)->Void = { _ in }
    var count:Int { pins.count }
    func hideAll() {
        for pin in pins { pin.orderOut(nil);pin.close() }
        pins = []
    }
    var windowNumbers:Set<CGWindowID> { Set(pins.filter(\.isVisible).map { CGWindowID(max(0,$0.windowNumber)) }) }

    func add(_ image: CGImage, frame: CGRect) {
        let pin = PinnedPicture(image, frame: frame)
        pin.copied = { [weak self] in self?.copy(image) }
        pin.edit = { [weak self] in self?.edit(image) }
        pin.save = { [weak self] in self?.save(image) }
        pin.closed = { [weak self, weak pin] in self?.pins.removeAll { $0 === pin } }
        pin.closeAll = { [weak self] in self?.hideAll() }
        pins.append(pin)
        pin.orderFrontRegardless()
    }
}

/// A picture that stays above all windows. It moves with the mouse and grows with the wheel.
final class PinnedPicture: NSPanel {
    var copied: () -> Void = {}, closed: () -> Void = {}, closeAll: () -> Void = {}
    var edit:()->Void = {},save:()->Void = {}
    private let ratio: CGFloat
    private let natural:CGSize

    init(_ image: CGImage, frame: CGRect) {
        ratio = CGFloat(image.height) / CGFloat(image.width)
        natural = frame.size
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
        let view = NSHostingView(rootView: PinnedView(image:image,copy:{ [weak self] in self?.copied() },close:{ [weak self] in self?.leave() },
                                                           edit:{ [weak self] in self?.edit() },save:{ [weak self] in self?.save() }))
        view.sizingOptions = []
        contentView = view
    }
    override var canBecomeKey: Bool { true }
    private func leave() { orderOut(nil);close();closed() }
    static func zoomed(_ box:CGRect,anchor:CGPoint,ratio:CGFloat,width:CGFloat,maximum:CGFloat) -> CGRect {
        let factor = min(max(width,min(62,maximum)),maximum)
        let x = min(1,max(0,anchor.x/max(1,box.width)))
        let y = min(1,max(0,anchor.y/max(1,box.height)))
        return .init(x:box.minX+(box.width-factor)*x,y:box.minY+(box.height-factor*ratio)*y,width:factor,height:factor*ratio)
    }
    private func zoom(_ next:CGFloat,at point:CGPoint) {
        let display = screen?.visibleFrame ?? .init(x:0,y:0,width:1600,height:960)
        let limit = min(display.width*3,display.height*3/ratio)
        let new = Self.zoomed(frame,anchor:point,ratio:ratio,width:next,maximum:limit)
        setFrame(new,display:true)
    }
    override func magnify(with event:NSEvent) {
        zoom(frame.width*max(0.1,1+event.magnification),at:event.locationInWindow)
    }
    override func smartMagnify(with event:NSEvent) {
        zoom(abs(frame.width-natural.width)<1 ? natural.width*1.75:natural.width,at:event.locationInWindow)
    }
    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        if event.type == .keyDown,event.modifierFlags.contains(.command) {
            switch event.keyCode {
            case 1:save()
            case 8:copied()
            case 14:edit()
            case 29:resetSize()
            case 13:leave()
            default:return super.performKeyEquivalent(with:event)
            }
            return true
        }
        return super.performKeyEquivalent(with:event)
    }

    override func scrollWheel(with event: NSEvent) {
        let step = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 1.6 : event.scrollingDeltaY * 14
        zoom(frame.width+step,at:event.locationInWindow)
    }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { leave() } else { super.keyDown(with: event) } }
    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        for (title, action) in [(tr("Скопіювати", "Copy"), #selector(copyPicture)),
                                (tr("Редагувати","Edit","Изменить"),#selector(editPicture)),
                                (tr("Зберегти як…","Save as…"),#selector(savePicture)),
                                (tr("Початковий розмір","Reset size","Вернуть размер"),#selector(resetSize)),
                                (tr("Закрити", "Close"), #selector(closePicture)), (tr("Закрити всі", "Close all"), #selector(closePictures))] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        if let contentView { NSMenu.popUpContextMenu(menu, with: event, for: contentView) }
    }
    @objc private func editPicture() { edit() }
    @objc private func savePicture() { save() }
    @objc private func resetSize() {
        zoom(natural.width,at:.init(x:frame.width/2,y:frame.height/2))
    }
    @objc private func copyPicture() { copied() }
    @objc private func closePicture() { leave() }
    @objc private func closePictures() { closeAll() }
}

private struct PinnedView: View {
    let image: CGImage
    let copy: () -> Void, close: () -> Void,edit:()->Void,save:()->Void
    @State private var hovered = false
    @State private var done = false

    var body: some View {
        Image(decorative: image, scale: 2).resizable().interpolation(.high)
            .clipShape(.rect(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.28), lineWidth: 1))
            .overlay(alignment: .topTrailing) {
                if hovered {
                    HStack(spacing: 2) {
                        if image.width > 150 {
                            button("pencil",tr("Редагувати","Edit","Изменить"),act:edit)
                            button("square.and.arrow.down",tr("Зберегти як…","Save as…"),act:save)
                        }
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
