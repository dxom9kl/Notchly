import Foundation
import Combine

@main
struct AwakePolicyTests {
    @MainActor static func main() {
        var now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var policy = AwakePolicy()
        precondition(policy.mode == .idle && policy.preferences.enabledRules.isEmpty)
        precondition(policy.preferences.requireAC && policy.preferences.batteryThreshold == 20)
        policy.start(until: now.addingTimeInterval(70), at: now)
        precondition(policy.nextTick(at: now) == now.addingTimeInterval(10))
        precondition(policy.remainingMinutes(at: now) == 2)
        now.addTimeInterval(10)
        precondition(policy.remainingMinutes(at: now) == 1)
        precondition(policy.nextTick(at: now) == policy.manualEnd)
        now.addTimeInterval(60)
        policy.expire(at: now)
        precondition(policy.mode == .idle && policy.nextTick(at: now) == nil)
        policy.start(until: now, at: now)
        policy.start(minutes: -1, at: now)
        precondition(!policy.manualActive)

        let suite = "notchly.awake.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var held = Set<Int>()
        var requests: [AwakePolicy.Mode] = []
        var allow = true
        let acquire: (AwakePolicy.Mode) -> AnyCancellable? = { mode in
            precondition(mode != .idle)
            guard allow else { return nil }
            let id = requests.count
            requests.append(mode)
            held.insert(id)
            return AnyCancellable { precondition(held.remove(id) != nil) }
        }
        let awake = AwakeController(defaults: defaults, clock: { now }, acquire: acquire)
        var marks: [(Bool, Double?)] = []
        awake.onMarkChange = { marks.append(($0, $1)) }
        precondition(marks.count == 1 && !marks[0].0)
        awake.updateInputs([.agent], onAC: false, percent: 80)
        awake.enabledRules = [.agent, .download, .presentation]
        precondition(!awake.active && requests.isEmpty)
        precondition(awake.signalDemand.isEmpty)
        // Explicitly choosing a current task bypasses AC-only automatic starts.
        awake.select(.agent, enabled: true)
        precondition(awake.active && awake.selectedReasons == [.agent])
        precondition(awake.signalDemand == [.agent])
        awake.updateActive([])
        awake.updateActive([.agent])
        precondition(!awake.active && awake.selectedReasons.isEmpty && held.isEmpty)
        precondition(awake.signalDemand.isEmpty)
        awake.updateInputs([.download], onAC: true, percent: 80)
        precondition(awake.signalDemand == awake.enabledRules)
        precondition(awake.active && !awake.displayActive)
        awake.updateActive([.download, .presentation])
        precondition(awake.displayActive && held.count == 1)
        awake.updateActive([.download])
        precondition(!awake.displayActive && awake.active && held.count == 1)
        precondition(requests == [.system, .system, .display, .system])
        awake.start(minutes: 30)
        precondition(awake.manualActive && awake.remainingFraction == 1)
        now.addTimeInterval(900)
        awake.refresh()
        precondition(awake.remainingMinutes == 15 && marks.last?.1 == 0.5)
        precondition(awake.activePreset == 30)
        awake.extend()
        precondition(awake.remainingMinutes == 30)
        precondition(awake.remainingFraction == 2.0 / 3)
        now.addTimeInterval(1800)
        awake.refresh()
        precondition(!awake.manualActive && awake.active && awake.remainingFraction == nil)
        precondition(awake.activePreset == nil)
        precondition(requests.count == 4 && held.count == 1)
        awake.repeatLast()
        precondition(awake.remainingMinutes == 30)
        awake.stopManual()
        precondition(awake.active && !awake.manualActive)

        // Stop must survive subsequent snapshots until the task ends.
        awake.stopAll()
        awake.updatePower(onAC: false, percent: 81)
        precondition(awake.signalDemand == [.download])
        awake.updateInputs([.download], onAC: true, percent: 81)
        precondition(!awake.active && held.isEmpty)
        awake.updateActive([.download, .agent])
        precondition(awake.activeReasons == [.agent])
        awake.updateActive([])
        awake.updateActive([.download])
        precondition(awake.activeReasons == [.download])
        awake.start(minutes: 0)
        awake.keepDisplayOn = true
        precondition(awake.displayActive && awake.manualEnd == nil && awake.manualActive)
        awake.updatePower(onAC: false, percent: 21)
        precondition(awake.displayActive && awake.activeReasons.isEmpty)
        awake.updatePower(onAC: false, percent: 20)
        precondition(awake.lowBattery && !awake.manualActive && !awake.active && held.isEmpty)
        precondition(awake.signalDemand == [.download])
        awake.start(minutes: 30)
        awake.select(.download, enabled: true)
        precondition(!awake.manualActive && !awake.active && awake.selectedReasons.isEmpty)
        awake.updatePower(onAC: true, percent: 20)
        precondition(!awake.active)
        awake.updateActive([])
        awake.requireAC = false
        awake.batteryThreshold = 30
        awake.updatePower(onAC: false, percent: 28)
        precondition(awake.signalDemand.isEmpty)
        awake.updatePower(onAC: false, percent: 31)
        precondition(awake.signalDemand == awake.enabledRules)
        awake.start(until: now.addingTimeInterval(10 * 60))
        precondition(awake.manualActive && awake.displayActive)
        now.addTimeInterval(7200)
        awake.refresh()
        precondition(!awake.active && held.isEmpty && marks.last?.0 == false)
        awake.start(minutes: 45)
        awake.shutdown()
        awake.updateActive([.download, .agent])
        precondition(held.isEmpty && !awake.active)

        // Settings and repeat duration survive. No open session is restored.
        let next = AwakeController(defaults: defaults, clock: { now }, acquire: acquire)
        precondition(!next.active && next.enabledRules == [.download, .agent, .presentation])
        precondition(next.keepDisplayOn && !next.requireAC && next.batteryThreshold == 30)
        allow = false
        next.repeatLast()
        precondition(next.failed && !next.active && held.isEmpty && next.remainingMinutes == 45)
        allow = true
        next.refresh()
        precondition(!next.failed && next.displayActive && held.count == 1)
        next.shutdown()
        precondition(held.isEmpty)
    }
}
