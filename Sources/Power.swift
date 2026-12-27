import Foundation
import IOKit
import IOKit.ps

/// A connected charger and the battery.
struct PowerState: Equatable,Sendable {
    enum Plug: Equatable,Sendable { case magSafe, usb }

    var level: Int
    var isCharging = true
    var isFull = false
    var plug = Plug.magSafe
    var watts: Int?
    /// Minutes until the battery is full. macOS needs about a minute to work it out.
    var minutes: Int?
    var onAC = true
}

extension PowerState {
    /// The widget also needs an unplugged reading. The charge notification
    /// only consumes the connected subset of these snapshots.
    static func snapshot(battery:[String:Any],adapter:[String:Any]?,magSafe:Bool) -> PowerState? {
        if let plugged = PowerState(battery:battery,adapter:adapter,magSafe:magSafe) { return plugged }
        guard battery[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              battery[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue,
              let current = battery[kIOPSCurrentCapacityKey] as? Int,current >= 0,
              let maxLevel = battery[kIOPSMaxCapacityKey] as? Int,maxLevel > 0 else { return nil }
        let percent = Int((min(1,Double(current)/Double(maxLevel))*100).rounded())
        let remaining = (battery[kIOPSTimeToEmptyKey] as? Int).flatMap { $0 > 0 ? $0:nil }
        return PowerState(level:percent,isCharging:false,isFull:percent == 100,minutes:remaining,onAC:false)
    }
    /// Nil when the Mac runs on its battery or has none.
    init?(battery: [String: Any], adapter: [String: Any]?, magSafe: Bool) {
        guard battery[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              battery[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
              let current = battery[kIOPSCurrentCapacityKey] as? Int,
              let most = battery[kIOPSMaxCapacityKey] as? Int, most > 0 else { return nil }
        level = min(100, max(0, Int((Double(current) / Double(most) * 100).rounded())))
        isFull = battery[kIOPSIsChargedKey] as? Bool == true || level == 100
        isCharging = battery[kIOPSIsChargingKey] as? Bool == true && !isFull
        plug = magSafe ? .magSafe : .usb
        if let value = adapter?[kIOPSPowerAdapterWattsKey] as? Int, value > 0 { watts = value }
        if isCharging, let value = battery[kIOPSTimeToFullChargeKey] as? Int, value > 0 { minutes = value }
    }
}

enum PowerSystem {
    static func sample() -> PowerState? {
        for battery in batteries() {
            guard battery[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let plugged = battery[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let adapter = plugged ? IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String:Any]:nil
            if let state = PowerState.snapshot(battery:battery,adapter:adapter,magSafe:plugged && isMagSafe()) { return state }
        }
        return nil
    }

    /// The charge without a charger, for the example in the settings.
    static func level() -> Int? { batteries().lazy.compactMap { $0[kIOPSCurrentCapacityKey] as? Int }.first }

    private static func batteries() -> [[String: Any]] {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return [] }
        return list.compactMap { IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any] }
    }

    /// Every port reports its own connection. The name of the driver depends on the chip.
    private static func isMagSafe() -> Bool {
        ["AppleHPMInterfaceType11", "AppleTCControllerType11"].contains { name in
            var ports: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &ports) == KERN_SUCCESS else { return false }
            defer { IOObjectRelease(ports) }
            var active = false
            while case let port = IOIteratorNext(ports), port != 0 {
                let value = IORegistryEntryCreateCFProperty(port, "ConnectionActive" as CFString, nil, 0)?.takeRetainedValue()
                if value as? Bool == true { active = true }
                IOObjectRelease(port)
            }
            return active
        }
    }
}

/// Notices when a charger is connected.
@MainActor
final class Power: ObservableObject {
    @Published private(set) var state: PowerState?
    var announce: (PowerState) -> Void = { _ in }
    @Published private(set) var battery:PowerState?
    var enabled = false { didSet { if enabled != oldValue { sync() } } }
    // With charging cards enabled the observer is already owned by the
    // panel. Widget visibility must not consume a pending plug or wake event.
    var inDock = false { didSet { if inDock != oldValue && !enabled { sync() } } }
    var suspended = false { didSet { if suspended != oldValue { sync() } } }
    private var needed:Bool { !suspended && (enabled || inDock) }
    private var notification:CFRunLoopSource?

    /// The display fell asleep while the Mac ran on its battery. A charger that is there afterwards is news.
    private var sleptOnBattery = false

    private func sync() {
        if suspended { sleptOnBattery = enabled && battery?.onAC == false }
        unplugging?.cancel()
        unplugging = nil
        if !enabled || suspended { following?.cancel();following = nil }
        if needed { listen() }
        else if let notification {
            CFRunLoopSourceInvalidate(notification)
            self.notification = nil
        }
        let value = needed ? read():nil
        if battery != value { battery = value }
        // A charger already present when an observer starts is not news.
        let connected = enabled && value?.onAC == true ? value:nil
        if sleptOnBattery, !suspended {
            sleptOnBattery = false
            if connected != nil { return changed() }
        }
        if state != connected { state = connected }
    }

    private let read: () -> PowerState?
    private let pace: Double
    private var unplugging: DispatchWorkItem?
    private var following: Task<Void, Never>?
    private let notifications:Bool

    /// The tests replace the source and run faster than real time.
    init(read: (() -> PowerState?)? = nil, pace: Double = 1) {
        self.read = read ?? PowerSystem.sample
        notifications = read == nil
        self.pace = pace
    }

    private func listen() {
        guard notifications,notification == nil else { return }
        let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let power = Unmanaged<Power>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { power.changed() }
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        notification = source
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
    }

    deinit {
        if let notification { CFRunLoopSourceInvalidate(notification) }
        following?.cancel()
        unplugging?.cancel()
    }
    func changed() {
        guard needed else { return }
        let reading = read()
        if battery != reading { battery = reading }
        guard enabled else { return }
        guard let next = reading,next.onAC else {
            // The contact can slip for a moment while the connector settles.
            guard state != nil, unplugging == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                unplugging = nil
                guard enabled,!suspended else { return }
                let next = read()
                if battery != next { battery = next }
                state = next?.onAC == true ? next:nil
            }
            unplugging = work
            // A confirmed return to battery needs only contact debounce.
            // A missing IOKit snapshot can last longer during negotiation.
            let delay = reading == nil ? 1.5 : 0.35
            return DispatchQueue.main.asyncAfter(deadline: .now() + delay * pace, execute: work)
        }
        unplugging?.cancel()
        unplugging = nil
        let isNew = state == nil
        if next != state { state = next }
        guard isNew else { return }
        announce(next)
        // The charger and the Mac agree on the power a moment later.
        following?.cancel()
        following = Task { [weak self, pace] in
            for _ in 0 ..< 8 {
                try? await Task.sleep(for: .seconds(0.6 * pace))
                guard !Task.isCancelled else { return }
                self?.changed()
            }
        }
    }
}
