import AppKit
import AVFoundation

@MainActor
final class FilmCamera:NSView {
    private let camera:AVCaptureVideoPreviewLayer
    private let area:FilmArea
    private let circle:Bool
    private var initial:CGRect = .zero
    private var origin:CGPoint = .zero
    private var resizing = false
    var moved:((FilmLens)->Void)?
    var current:FilmLens? { window.flatMap { area.position($0.frame) } }
    init(session:AVCaptureSession,area:FilmArea,circle:Bool) {
        camera = AVCaptureVideoPreviewLayer(session:session)
        self.area = area;self.circle = circle
        super.init(frame:.zero)
        wantsLayer = true
        camera.videoGravity = .resizeAspectFill
        if let connection = camera.connection,connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        camera.masksToBounds = true
        camera.borderColor = NSColor.white.withAlphaComponent(0.65).cgColor
        camera.backgroundColor = NSColor.black.cgColor
        camera.borderWidth = 1.4
        layer?.addSublayer(camera)
        toolTip = tr("Перетягни камеру або потягни за край, щоб змінити розмір.",
                     "Drag the camera to move it. Drag the edge to resize.",
                     "Перетащи камеру за центр или потяни за край, чтобы изменить размер.")
    }
    required init?(coder:NSCoder) { nil }
    override func layout() {
        super.layout()
        CATransaction.begin();CATransaction.setDisableActions(true)
        camera.frame = bounds
        camera.cornerRadius = bounds.width*(circle ? 0.5:0.14)
        CATransaction.commit()
    }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow:Bool { false }
    private func distance(_ p:CGPoint) -> CGFloat {
        if circle { return hypot(p.x-initial.midX,p.y-initial.midY) }
        return max(abs(p.x-initial.midX),abs(p.y-initial.midY))
    }
    override func mouseDown(with event:NSEvent) {
        guard let panel = window else { return }
        initial = panel.frame;origin = NSEvent.mouseLocation
        resizing = distance(origin) >= initial.width/2-12
        NSCursor.closedHand.push()
    }
    override func mouseDragged(with event:NSEvent) { update(snap:false) }
    override func mouseUp(with event:NSEvent) { NSCursor.pop();update(snap:true) }
    private func update(snap:Bool) {
        guard let window,!initial.isEmpty else { return }
        let p = NSEvent.mouseLocation
        let center = CGPoint(x:initial.midX+(resizing ? 0:p.x-origin.x),y:initial.midY+(resizing ? 0:p.y-origin.y))
        let size = initial.width+(resizing ? 2*(distance(p)-distance(origin)):0)
        window.setFrame(area.positioned(size,at:center,snap:snap),display:true)
        if let current { moved?(current) }
    }
    override func scrollWheel(with event:NSEvent) {
        guard let window else { return }
        let frame = window.frame
        let factor:CGFloat = event.hasPreciseScrollingDeltas ? 0.65:6
        let s = frame.width+event.scrollingDeltaY*factor
        window.setFrame(area.positioned(s,at:.init(x:frame.midX,y:frame.midY)),display:true)
        if let current { moved?(current) }
    }
    func disconnect() { moved = nil;camera.session = nil }
}
