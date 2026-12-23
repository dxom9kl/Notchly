import CoreGraphics
import Foundation

/// Moves made-up fingers over the trackpad.
@main
struct SwipeTests {
    /// Plays a gesture and collects what became of it. The last pages have no neighbor on one side.
    struct Fingers {
        var reader = SwipeReader()
        var time = 100.0
        var scrolls: (CGFloat) -> Bool = { _ in false }
        var leads: (Int) -> Bool = { _ in true }

        mutating func play(_ moves: [(CGFloat, CGFloat)], pace: Double = 0.008, pause: Double = 0, coast: [CGFloat] = []) -> [SwipeReader.Answer] {
            var answers: [SwipeReader.Answer] = []
            for (index, move) in moves.enumerated() {
                answers.append(reader.read(index == 0 ? .began : .moved, move.0, move.1, at: time, scrolls: scrolls, leads: leads))
                time += pace
            }
            time += pause
            answers.append(reader.read(.ended, 0, 0, at: time, scrolls: scrolls, leads: leads))
            for dx in coast { answers.append(reader.read(.coasts, dx, 0, at: time, scrolls: scrolls, leads: leads)) }
            return answers
        }
    }

    static func turns(_ answers: [SwipeReader.Answer]) -> [Int] { answers.compactMap { if case .turn(let step) = $0 { step } else { nil } } }

    @MainActor static func main() {
        var fingers = Fingers()
        // To the left comes the next page, to the right the one before. One swipe is one page, however long it is and however far it coasts.
        let left = fingers.play(Array(repeating: (-9, 1), count: 60), coast: [-40, -30, -20, -10])
        precondition(turns(left) == [1] && left.last == .nothing && !left.contains(.scroll))
        precondition(turns(fingers.play(Array(repeating: (9, -1), count: 60), coast: [40, 20])) == [-1])
        // Before the page turns, it goes along.
        guard case .follow(let way) = left[3] else { fatalError("\(left[3])") }
        precondition(way == -36)

        // Slow and short is nothing, quick and short is enough, and back again is nothing too.
        precondition(fingers.play(Array(repeating: (-3, 0), count: 10), pace: 0.03, pause: 0.2).last == .back)
        precondition(turns(fingers.play([(-6, 0), (-12, 0), (-12, 1)])) == [1])
        precondition(turns(fingers.play([(-15, 0), (-15, 0), (10, 0), (12, 0)])).isEmpty)

        // Up and down belongs to the lists from the first event to the last, also with a little drift.
        for down in [fingers.play([(0, -1), (0, -2), (1, -6), (8, -20), (30, -30)], coast: [-10]), fingers.play([(-5, -6), (-20, -20), (-60, -10)], coast: [-50])] {
            precondition(turns(down).isEmpty && down.last == .scroll && down.drop { $0 == .wait }.allSatisfy { $0 == .scroll })
        }
        // Fingers that only rest and leave.
        precondition(fingers.play([(0, 0), (1, 0)]) == [.wait, .wait, .scroll])

        // Cards that can still move to this side go first. At their end the page turns.
        fingers.scrolls = { $0 < 0 }
        let cards = fingers.play(Array(repeating: (-9, 0), count: 30), coast: [-20])
        precondition(turns(cards).isEmpty && cards.last == .scroll && turns(fingers.play(Array(repeating: (9, 0), count: 30))) == [-1])

        // At the end of the menu the page only gives a little.
        fingers.scrolls = { _ in false }
        fingers.leads = { $0 < 0 }
        let end = fingers.play(Array(repeating: (-9, 0), count: 30), coast: [-20])
        precondition(turns(end).isEmpty && end.contains(.back) && end.last == .nothing)
        let free = PageSwipe.give(-SwipeReader.enough, free: true), stuck = PageSwipe.give(-SwipeReader.enough, free: false)
        precondition(free < -20 && free > -30 && stuck > free && PageSwipe.give(-5000, free: false) > -30 && PageSwipe.give(0, free: true) == 0)

        // A gesture that began over another window.
        var late = SwipeReader()
        precondition(late.read(.moved, -90, 0, at: 1, scrolls: { _ in false }, leads: { _ in true }) == .scroll && late.read(.coasts, -90, 0, at: 1, scrolls: { _ in false }, leads: { _ in true }) == .scroll)

        // The page that leaves keeps its place, the one that comes begins at zero.
        let swipe = PageSwipe()
        swipe.follow(-40, page: "Home", free: true)
        swipe.turned(to: "Files")
        let gone = swipe.shift.x
        precondition(swipe.shift.page == "Home" && gone < 0)
        swipe.leave(1, page: "Home")
        precondition(swipe.shift.page == "Home" && swipe.shift.x == gone - 90)
        swipe.turned(to: "Home")
        precondition(swipe.shift.x == 0)
        print("PASS — swipes to both sides, short and quick ones, lists, cards and both ends of the menu")
    }
}
