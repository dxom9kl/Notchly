import Foundation
import CoreGraphics

/// Choose the closest unobstructed part of one Dock. All coordinates are
/// relative to the actual display, including arrangements to the left.
enum FriendPath {
    static func lane(rail:CGRect,center:CGFloat,halfWidth:CGFloat,height:CGFloat,obstacles:[CGRect]) -> ClosedRange<CGFloat>? {
        let pad = halfWidth+5
        guard rail.width >= 2*pad else { return nil }
        var spans = [pad...(rail.width-pad)]
        for obstacle in obstacles where obstacle.minY < rail.maxY+height && obstacle.maxY > rail.maxY-3 {
            let low = obstacle.minX-rail.minX-halfWidth-11
            let high = obstacle.maxX-rail.minX+halfWidth+11
            var next:[ClosedRange<CGFloat>] = []
            for run in spans {
                if high <= run.lowerBound || low >= run.upperBound { next.append(run);continue }
                if low > run.lowerBound { next.append(run.lowerBound...low) }
                if high < run.upperBound { next.append(high...run.upperBound) }
            }
            spans = next
        }
        func distance(_ span:ClosedRange<CGFloat>) -> CGFloat {
            abs(min(max(center,span.lowerBound),span.upperBound)-center)
        }
        return spans.min {
            let a = distance($0),b = distance($1)
            if a == b { return ($0.upperBound-$0.lowerBound) > ($1.upperBound-$1.lowerBound) }
            return a < b
        }
    }
}

/// A short local throw under gravity. Fixed substeps keep rebounds
/// consistent even if the host misses a display update. Positive Y is down.
struct FriendThrow {
    static let floor:CGFloat = 4
    private(set) var offset:CGSize
    private(set) var velocity:CGSize
    private(set) var elapsed:Double = 0
    private(set) var settled = false

    static func clamp(_ value:CGSize) -> CGSize {
        .init(width:min(5,max(-138,value.width)),height:min(floor,max(-82,value.height)))
    }
    init(start:CGSize,predicted:CGSize) {
        offset = Self.clamp(start)
        velocity = CGSize(width:min(480,max(-480,(predicted.width-start.width)*3.4)),
                          height:min(-30,max(-400,(predicted.height-start.height)*3.4)))
    }
    mutating func step(_ delta:Double) {
        guard !settled,delta.isFinite,delta > 0 else { return }
        var remaining = min(0.12,delta)
        while remaining > 0.000001 {
            let dt = min(1.0/120,remaining)
            velocity.height += 730*dt
            offset.width += velocity.width*dt
            offset.height += velocity.height*dt
            if offset.width > 5 || offset.width < -138 { velocity.width *= -0.68 }
            if offset.height < -82 { velocity.height *= -0.58 }
            if offset.height >= Self.floor {
                velocity.height *= -0.51
                if abs(velocity.height) < 12 { velocity.height = 0 }
                velocity.width *= 0.76
            }
            offset = Self.clamp(offset)
            remaining -= dt
            elapsed += dt
        }
        if elapsed >= 1.7 || (offset.height == Self.floor && velocity.height == 0 && abs(velocity.width) < 4) {
            settled = true
        }
    }
}
