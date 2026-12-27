import AppKit
import Combine
import IOKit.pwr_mgt

/// The only owner of the menu's power assertion. Changing modes acquires the
/// new assertion before releasing the old one, without changing pmset or the
/// user's lock settings.
@MainActor
final class AwakeController: ObservableObject {
    #if NOTCHLY_TEST_FIXTURES
    static let shared = AwakeController(defaults:UserDefaults(suiteName:"Notchly.test.awake."+UUID().uuidString)!,
                                        acquire:{ _ in AnyCancellable {} })
    #else
    static let shared = AwakeController()
    #endif
    private static let key = "notchly.awake.preferences"
    private struct Status: Equatable {
        var policy: AwakePolicy
        var remainingMinutes: Int?
        var remainingFraction: Double?
        var failed = false
    }

    @Published private var status: Status
    private let defaults: UserDefaults
    private let clock: () -> Date
    private let acquire: (AwakePolicy.Mode) -> AnyCancellable?
    private let live: Bool
    private var assertion: AnyCancellable?
    private var observers = Set<AnyCancellable>()
    private var timer: Timer?
    private var stopped = false

    var onMarkChange: ((Bool, Double?) -> Void)? {
        didSet { onMarkChange?(active, remainingFraction) }
    }

    var enabledRules: Set<AwakeReason> {
        get { status.policy.preferences.enabledRules }
        set { configure { $0.enabledRules = newValue } }
    }
    var keepDisplayOn: Bool {
        get { status.policy.preferences.keepDisplayOn }
        set { configure { $0.keepDisplayOn = newValue } }
    }
    var requireAC: Bool {
        get { status.policy.preferences.requireAC }
        set { configure { $0.requireAC = newValue } }
    }
    var batteryThreshold: Int {
        get { status.policy.preferences.batteryThreshold }
        set { configure { $0.batteryThreshold = newValue } }
    }
    var active: Bool { !status.failed && status.policy.mode != .idle }
    var displayActive: Bool { active && status.policy.mode == .display }
    var failed: Bool { status.failed }
    var onAC: Bool { status.policy.onAC }
    var lowBattery: Bool { status.policy.lowBattery }
    var activeReasons: Set<AwakeReason> { status.policy.activeReasons }
    var availableReasons: Set<AwakeReason> { status.policy.available }
    var selectedReasons: Set<AwakeReason> { status.policy.selected }
    var signalDemand: Set<AwakeReason> { status.policy.signalDemand }
    var manualActive: Bool { status.policy.manualActive }
    var activePreset: Int? { status.policy.activePreset }
    var manualEnd: Date? { status.policy.manualEnd }
    var remainingMinutes: Int? { status.remainingMinutes }
    var remainingFraction: Double? { status.remainingFraction }

    /// Supplying an assertion factory keeps tests entirely off the power
    /// management system, including timers and workspace notifications.
    init(defaults: UserDefaults = .standard, clock: @escaping () -> Date = Date.init,
         acquire: ((AwakePolicy.Mode) -> AnyCancellable?)? = nil) {
        self.defaults = defaults
        self.clock = clock
        self.acquire = acquire ?? Self.hold
        self.live = acquire == nil
        let prefs = defaults.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode(AwakePolicy.Preferences.self, from: $0)
        } ?? AwakePolicy.Preferences()
        status = Status(policy: AwakePolicy(preferences: prefs))
        guard live else { return }
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemClockDidChange))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &observers)
    }

    func start(minutes: Int) { update { $0.start(minutes: minutes, at: $1) } }
    func start(until end: Date) { update { $0.start(until: end, at: $1) } }
    func repeatLast() { start(minutes: status.policy.preferences.lastMinutes) }
    func extend() { update { $0.extend(at: $1) } }
    func stopManual() { update { policy, _ in policy.stopManual() } }
    func stopAll() { update { policy, _ in policy.stopAll() } }
    func resetPreferences() {
        update { policy, _ in
            policy.stopAll()
            policy.configure { $0 = .init() }
        }
    }
    func select(_ reason: AwakeReason, enabled: Bool) {
        update { policy, _ in policy.select(reason, enabled: enabled) }
    }
    func updateInputs(_ available: Set<AwakeReason>, onAC: Bool, percent: Int?) {
        update { policy, _ in policy.inputs(available, onAC: onAC, percent: percent) }
    }
    func updateActive(_ active: Set<AwakeReason>) {
        updateInputs(active, onAC: onAC, percent: status.policy.percent)
    }
    func updatePower(onAC: Bool, percent: Int?) {
        updateInputs(availableReasons, onAC: onAC, percent: percent)
    }
    func refresh() { update(force: true) { _, _ in } }

    func shutdown() {
        stopAll()
        stopped = true
        observers.removeAll()
        timer?.invalidate()
        timer = nil
        assertion = nil
        onMarkChange = nil
    }

    private func configure(_ edit: (inout AwakePolicy.Preferences) -> Void) {
        update { policy, _ in policy.configure(edit) }
    }

    private func update(force: Bool = false, _ edit: (inout AwakePolicy, Date) -> Void) {
        guard !stopped else { return }
        let now = clock()
        var next = status
        next.policy.expire(at: now)
        edit(&next.policy, now)
        guard force || status.failed || status.policy != next.policy else { return }
        if status.policy.preferences != next.policy.preferences,
           let data = try? JSONEncoder().encode(next.policy.preferences) {
            defaults.set(data, forKey: Self.key)
        }

        let mode = next.policy.mode
        if mode != status.policy.mode || status.failed {
            assertion = mode == .idle ? nil : acquire(mode)
            next.failed = mode != .idle && assertion == nil
        }
        next.remainingMinutes = next.policy.remainingMinutes(at: now)
        next.remainingFraction = next.failed ? nil : next.policy.remainingFraction(at: now)
        if force || status.policy.manualEnd != next.policy.manualEnd {
            schedule(next.policy.nextTick(at: now))
        }
        let wasActive = active, oldFraction = remainingFraction
        if status != next { status = next }
        if active != wasActive || remainingFraction != oldFraction {
            onMarkChange?(active, remainingFraction)
        }
    }

    private func schedule(_ next: Date?) {
        timer?.invalidate()
        timer = nil
        guard live, let next else { return }
        let tick = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(tick, forMode: .common)
        timer = tick
    }

    private static func hold(_ mode: AwakePolicy.Mode) -> AnyCancellable? {
        let type = mode == .display ? kIOPMAssertionTypePreventUserIdleDisplaySleep
                                    : kIOPMAssertionTypePreventUserIdleSystemSleep
        var id = IOPMAssertionID()
        let result = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                "Notchly Awake" as CFString, &id)
        guard result == kIOReturnSuccess else { return nil }
        return AnyCancellable { IOPMAssertionRelease(id) }
    }

    deinit { timer?.invalidate() }
}
