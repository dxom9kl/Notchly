import Foundation

@main @MainActor
struct NotchHoverTests {
    static func main() {
        var taps = 0, opens = 0
        var eligible = true
        var scheduled = [(TimeInterval, DispatchWorkItem)]()
        let hover = NotchHover(tap: { taps += 1 }, schedule: { scheduled.append(($0, $1)) })
        func enter(_ delay: Double = 0.16) {
            hover.begin(delay: delay, eligible: { eligible }, open: { opens += 1 })
        }
        func run() {
            for (_, work) in scheduled { work.perform() }
            scheduled.removeAll()
        }

        // A tracking-area refresh can repeat mouseEntered for the same visit.
        enter()
        enter()
        precondition(scheduled.map { $0.0 } == [0.05, 0.16])
        scheduled.removeFirst().1.perform()
        precondition(taps == 1 && opens == 0)
        run()
        precondition(taps == 1 && opens == 1)

        // Fast click, then click after the early tap. No delayed second open.
        enter()
        hover.confirm()
        run()
        precondition(taps == 2 && opens == 1)
        enter()
        scheduled.removeFirst().1.perform()
        hover.confirm()
        run()
        precondition(taps == 3 && opens == 1)

        // Opening without an armed hover (hover disabled).
        hover.confirm()
        precondition(taps == 4 && opens == 1)
        enter()
        hover.cancel()
        run()
        eligible = false
        enter()
        run()
        precondition(taps == 4 && opens == 1)

        // Leave after feedback, then re-enter with instant opening.
        eligible = true
        enter(0.6)
        scheduled.removeFirst().1.perform()
        hover.cancel()
        enter(0)
        run()
        precondition(taps == 6 && opens == 2)
        print("PASS — one tap per notch entry, click, cancellation, re-entry and configured delay")
    }
}
