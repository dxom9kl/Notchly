import Foundation
import Combine

@main
struct ClockPulseTests {
    @MainActor
    static func main() {
        let pulse = ClockPulse(live:false)
        let start = Date(timeIntervalSinceReferenceDate:60_000)
        var ticks = 0,minutes = 0
        let m = pulse.minutes.$date.dropFirst().sink { _ in minutes += 1 }
        let s = pulse.seconds.$date.dropFirst().sink { _ in ticks += 1 }
        pulse.use([.seconds,.world,.time,.flip,.dial])
        pulse.advance(start,force:true)
        ticks = 0;minutes = 0
        for second in 1...3_600 { pulse.advance(start+Double(second)) }
        precondition(pulse.cadence == 1 && ticks == 3600 && minutes == 60)
        pulse.use([.dial,.calendar,.yearDots])
        precondition(pulse.cadence == 60)
        pulse.advance(start,force:true)
        ticks = 0;minutes = 0
        for second in 1...3_600 { pulse.advance(start+Double(second)) }
        precondition(ticks == 0 && minutes == 60)
        pulse.use([])
        for second in 1...7_200 { pulse.advance(start+Double(second)) }
        precondition(ticks == 0 && minutes == 60 && pulse.cadence == 0)
        let active = ClockPulse()
        active.use([.seconds,.world])
        let old = active.seconds.date
        RunLoop.main.run(until:Date(timeIntervalSinceNow:1.2))
        precondition(active.seconds.date != old)
        active.use([])
        let atRest = active.seconds.date
        RunLoop.main.run(until:Date(timeIntervalSinceNow:1.2))
        precondition(active.seconds.date == atRest)
        withExtendedLifetime((m,s)) {}
        print("PASS — one live clock source, zero hidden updates and 14,400 synthetic ticks with minute coalescing")
    }
}
