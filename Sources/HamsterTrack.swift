import AppKit
import SwiftUI

/// Smooth translation is a compositor animation. Walking only swaps a cached
/// 36×36 image at the gait cadence, without animating a SwiftUI button tree.
/// The regular button takes over for interaction, the wake stretch and naps.
@MainActor
final class HamsterTrack: ObservableObject {
    private let sprite = CALayer()
    private(set) var center:CGFloat = 0
    private(set) var time:TimeInterval = 0
    private(set) var sign:CGFloat = 1
    private var previous:HamsterSprite.Pose?
    private var connected = false

    init() {
        sprite.anchorPoint = CGPoint(x:0.5,y:0)
        sprite.magnificationFilter = .nearest
        sprite.minificationFilter = .nearest
        sprite.contentsGravity = .resize
        sprite.shadowColor = CGColor(gray:0,alpha:1)
        sprite.shadowOpacity = 0.21
        sprite.shadowRadius = 0.8
        sprite.shadowOffset = CGSize(width:0,height:-0.6)
    }
    func attach(to host:NSView) {
        host.wantsLayer = true
        guard let root = host.layer else { return }
        if sprite.superlayer !== root {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            root.addSublayer(sprite)
            CATransaction.commit()
        }
        connected = true
    }
    func detach(from host:NSView) {
        guard sprite.superlayer === host.layer else { return }
        sprite.removeAllAnimations()
        sprite.removeFromSuperlayer()
        connected = false
    }
    var displayedCenter:CGFloat {
        guard connected,let current = sprite.presentation()?.position.x,
              abs(current-center) < 7 else { return center }
        return current
    }
    @discardableResult
    func present(_ pose:HamsterSprite.Pose,at x:CGFloat,time:Double,sign:CGFloat,side:CGFloat,
                 interpolating:Bool) -> HamsterSprite.Sample {
        let image = HamsterSprite.sample(pose)
        let from = displayedCenter
        let linear = interpolating && connected && abs(from-x) < 7 && previous != nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if previous != pose { sprite.contents = image.frame }
        if sprite.bounds.width != side { sprite.bounds = CGRect(x:0,y:0,width:side,height:side) }
        if self.sign != sign { sprite.setAffineTransform(CGAffineTransform(scaleX:sign,y:1)) }
        sprite.position = CGPoint(x:x,y:0)
        if linear,from != x {
            let move = CABasicAnimation(keyPath:"position.x")
            move.fromValue = from; move.toValue = x;move.duration = 1.0/12
            move.timingFunction = CAMediaTimingFunction(name:.linear)
            sprite.add(move,forKey:"walk")
        } else { sprite.removeAnimation(forKey:"walk") }
        CATransaction.commit()
        previous = pose
        center = x
        self.sign = sign
        self.time = time
        return image
    }
}

struct HamsterLane: NSViewRepresentable {
    let track:HamsterTrack

    final class Lane:NSView {
        weak var track:HamsterTrack?
        override func hitTest(_ point:NSPoint) -> NSView? { nil }
    }
    func makeNSView(context:Context) -> Lane {
        let lane = Lane()
        lane.track = track
        track.attach(to:lane)
        return lane
    }
    func updateNSView(_ view:Lane,context:Context) {
        if view.track !== track {
            view.track?.detach(from:view)
            view.track = track
            track.attach(to:view)
        }
    }
    static func dismantleNSView(_ view:Lane,coordinator:()) {
        view.track?.detach(from:view)
    }
}
