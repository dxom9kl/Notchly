import Foundation

enum AwakeReason: String, CaseIterable, Hashable, Codable, Sendable {
    case agent, download, build, conversion, meeting, externalDisplay, power, presentation
}

/// Pure session state. Only preferences survive a restart. Recorders have
/// independent power assertions and never participate in this policy.
struct AwakePolicy: Equatable {
    enum Mode { case idle, system, display }

    struct Preferences: Codable, Equatable {
        var enabledRules: Set<AwakeReason> = []
        var keepDisplayOn = false
        var requireAC = true
        var batteryThreshold = 20
        var lastMinutes = 60
    }

    private enum Manual: Equatable {
        case indefinite
        case timed(start: Date, end: Date)
    }

    private(set) var preferences: Preferences
    private(set) var onAC = false
    private(set) var percent: Int?
    private(set) var available: Set<AwakeReason> = []
    private(set) var selected: Set<AwakeReason> = []
    private var dismissed: Set<AwakeReason> = []
    private var manual: Manual?

    init(preferences: Preferences = Preferences()) {
        self.preferences = preferences
        self.preferences.lastMinutes = max(0, preferences.lastMinutes)
        self.preferences.batteryThreshold = min(100, max(0, preferences.batteryThreshold))
    }

    var lowBattery: Bool {
        guard !onAC, let percent, preferences.batteryThreshold > 0 else { return false }
        return percent <= preferences.batteryThreshold
    }

    /// A stopped task must be observed until it actually ends. Dropping its
    /// detector would look like a falling edge and undo Stop on the next scan.
    var signalDemand: Set<AwakeReason> {
        let automatic = preferences.enabledRules
        if lowBattery || (preferences.requireAC && !onAC) {
            return selected.union(automatic.intersection(dismissed))
        }
        return selected.union(automatic)
    }

    var activeReasons: Set<AwakeReason> {
        guard !lowBattery else { return [] }
        // AC-only applies to unattended starts, not an explicit session.
        guard onAC || !preferences.requireAC else { return selected }
        return available.intersection(preferences.enabledRules).subtracting(dismissed).union(selected)
    }

    var mode: Mode {
        let reasons = activeReasons
        guard !lowBattery, manualActive || !reasons.isEmpty else { return .idle }
        return preferences.keepDisplayOn || reasons.contains(.presentation) ? .display : .system
    }

    mutating func configure(_ edit: (inout Preferences) -> Void) {
        let previous = preferences.enabledRules
        edit(&preferences)
        preferences.batteryThreshold = min(100, max(0, preferences.batteryThreshold))
        dismissed.subtract(preferences.enabledRules.subtracting(previous))
        if lowBattery { stopAll() }
    }

    /// The source has already removed expired downloads and stale agents.
    /// Input changes arrive together, so disconnecting power never briefly
    /// starts a protected session on battery.
    mutating func inputs(_ reasons: Set<AwakeReason>, onAC: Bool, percent: Int?) {
        self.onAC = onAC
        self.percent = percent.flatMap { (0...100).contains($0) ? $0 : nil }
        available = reasons
        dismissed.formIntersection(reasons)
        selected.formIntersection(reasons)
        if lowBattery { stopAll() }
    }

    mutating func select(_ reason: AwakeReason, enabled: Bool) {
        guard !lowBattery, available.contains(reason) else { return }
        if enabled {
            selected.insert(reason)
            dismissed.remove(reason)
        } else {
            selected.remove(reason)
            dismissed.insert(reason)
        }
    }

    var manualActive: Bool { manual != nil }
    /// A preset belongs to the session. Never infer it from the countdown.
    private(set) var activePreset: Int?
    var manualEnd: Date? {
        if case let .timed(_, end) = manual { return end }
        return nil
    }

    func remainingMinutes(at now: Date) -> Int? {
        guard let end = manualEnd else { return nil }
        return Int(ceil(max(0, end.timeIntervalSince(now)) / 60))
    }

    func remainingFraction(at now: Date) -> Double? {
        guard case let .timed(start, end) = manual else { return nil }
        return min(1, max(0, end.timeIntervalSince(now) / end.timeIntervalSince(start)))
    }

    /// Only the next change to the minute label, or the exact deadline.
    func nextTick(at now: Date) -> Date? {
        guard let end = manualEnd, let minutes = remainingMinutes(at: now) else { return nil }
        return end.addingTimeInterval(-TimeInterval(max(0, minutes - 1)) * 60)
    }

    mutating func start(minutes: Int, at now: Date) {
        guard !lowBattery, minutes >= 0 else { return }
        if minutes == 0 {
            manual = .indefinite
            preferences.lastMinutes = 0
        } else {
            start(until: now.addingTimeInterval(TimeInterval(minutes) * 60), at: now)
        }
        activePreset = minutes
    }

    mutating func start(until end: Date, at now: Date) {
        guard !lowBattery, end > now, end <= Date.distantFuture else { return }
        manual = .timed(start: now, end: end)
        activePreset = nil
        preferences.lastMinutes = remainingMinutes(at: now) ?? 60
    }

    mutating func extend(at now: Date) {
        expire(at: now)
        guard !lowBattery else { return }
        switch manual {
        case let .timed(start, end):
            manual = .timed(start: start, end: end.addingTimeInterval(15 * 60))
        case nil: start(minutes: 15, at: now)
        case .indefinite: break
        }
    }

    mutating func expire(at now: Date) {
        if let end = manualEnd, end <= now { stopManual() }
    }

    mutating func stopManual() { manual = nil; activePreset = nil }

    mutating func stopAll() {
        stopManual()
        selected.removeAll()
        // Clear on the falling edge of each signal. A refresh of the same
        // active task must not undo the user's Stop.
        dismissed = available
    }
}
