import Foundation
import IOKit
import IOKit.ps

/// A connected charger and the battery.
struct PowerState: Equatable {
    enum Plug: Equatable { case magSafe, usb }

    var level: Int
    var isCharging = true
    var isFull = false
    var plug = Plug.magSafe
    var watts: Int?
    /// Minutes until the battery is full. macOS needs about a minute to work it out.
    var minutes: Int?
}

extension PowerState {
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
    static func read() -> PowerState? {
        for battery in batteries() {
            let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any]
            if let state = PowerState(battery: battery, adapter: adapter, magSafe: isMagSafe()) { return state }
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
    var enabled = false {
        didSet {
            guard enabled != oldValue else { return }
            if enabled { listen() }
            unplugging?.cancel()
            unplugging = nil
            // A charger that was already there is not news.
            state = enabled ? read() : nil
        }
    }

    private let read: () -> PowerState?
    private let pace: Double
    private var unplugging: DispatchWorkItem?
    private var following: Task<Void, Never>?
    private var listening = false

    /// The tests replace the source and run faster than real time.
    init(read: @escaping () -> PowerState? = PowerSystem.read, pace: Double = 1) {
        self.read = read
        self.pace = pace
    }

    private func listen() {
        guard !listening else { return }
        listening = true
        let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let power = Unmanaged<Power>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { power.changed() }
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        // The app keeps this object until it quits.
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
    }

    func changed() {
        guard enabled else { return }
        guard let next = read() else {
            // The contact can slip for a moment while the connector settles.
            guard state != nil, unplugging == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                unplugging = nil
                state = read()
            }
            unplugging = work
            return DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 * pace, execute: work)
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
