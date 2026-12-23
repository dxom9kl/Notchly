import Combine
import CoreGraphics
import Foundation

/// Understands two fingers on the trackpad. A swipe to the side turns the page, everything else belongs to the lists.
struct SwipeReader {
    enum Step { case began, moved, ended, coasts }
    enum Answer: Equatable {
        /// The direction isn't clear yet.
        case wait
        /// The lists get it, together with everything that has waited.
        case scroll
        /// The page goes along with the fingers.
        case follow(CGFloat)
        case turn(Int)
        /// The fingers have left too early.
        case back
        /// The rest of a swipe that is already over.
        case nothing
    }

    /// The way that turns a page, in points. One swipe turns one page, however long it is.
    static let enough: CGFloat = 52
    private enum State { case lists, unclear, swipes, over }
    private var state = State.lists
    private var way = CGSize.zero
    private var last: [(time: TimeInterval, dx: CGFloat)] = []

    /// `scrolls` tells whether a list under the mouse can still go to this side, `leads` whether a page comes next.
    mutating func read(_ step: Step, _ dx: CGFloat, _ dy: CGFloat, at time: TimeInterval,
                       scrolls: (CGFloat) -> Bool, leads: (Int) -> Bool) -> Answer {
        if step == .began { (state, way, last) = (.unclear, .zero, []) }
        // A gesture that began somewhere else stays with the lists as well.
        if state == .lists { return .scroll }
        if state == .over || step == .coasts { return .nothing }

        way.width += dx
        way.height += dy
        last = last.filter { time - $0.time < 0.08 } + [(time, dx)]
        if state == .unclear {
            let steep = abs(way.height) >= 4 && abs(way.height) * 1.5 >= abs(way.width)
            if !steep, abs(way.width) < 8, step != .ended { return .wait }
            if steep || abs(way.width) < 8 || scrolls(way.width) {
                state = .lists
                return .scroll
            }
            state = .swipes
        }

        // The content goes to the left, and the next page comes from the right.
        let next = way.width < 0 ? 1 : -1
        // A quick swipe can be short.
        let speed = last.reduce(0) { $0 + $1.dx } / 0.08, reach = step == .ended ? way.width + speed * 0.1 : way.width
        if leads(next), reach * way.width > 0, abs(reach) >= Self.enough {
            state = .over
            return .turn(next)
        }
        guard step != .ended else {
            state = .over
            return .back
        }
        return .follow(way.width)
    }
}

/// How far the open page has gone along with the fingers.
@MainActor
final class PageSwipe: ObservableObject {
    /// The page keeps its place while it leaves. The one that comes begins at zero.
    @Published private(set) var shift: (page: String, x: CGFloat) = ("", 0)

    /// It resists more and more, and most of all where no page comes next.
    static func give(_ way: CGFloat, free: Bool) -> CGFloat {
        let room: CGFloat = free ? 80 : 30
        return (way < 0 ? -room : room) * (1 - 1 / (abs(way) * 0.7 / room + 1))
    }

    func follow(_ way: CGFloat, page: String, free: Bool) { shift = (page, Self.give(way, free: free)) }
    func release() { if shift.x != 0 { shift.x = 0 } }
    /// The page that turns goes on in the direction of the fingers.
    func leave(_ step: Int, page: String) { shift = (page, (shift.page == page ? shift.x : 0) - CGFloat(step) * 90) }
    func turned(to page: String) { if shift.page == page { shift = ("", 0) } }
}
