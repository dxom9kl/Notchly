import Combine
import CoreAudio
import Foundation
import UniformTypeIdentifiers

/// Battery levels in percent. AirPods Max have a single battery.
struct AirPodsCharge: Equatable {
    static let low = 20
    var left: Int?, right: Int?, box: Int?, single: Int?

    /// The level that matters while listening, so the case doesn't count.
    var lowest: Int? { [left, right, single].compactMap { $0 }.min() }
    var isLow: Bool { (lowest ?? 100) <= Self.low }
}

extension AirPodsCharge {
    /// Finds the connected pair in the report of `system_profiler SPBluetoothDataType -json`.
    init?(report: Data, product: Int) {
        guard let root = try? JSONSerialization.jsonObject(with: report) as? [String: Any],
              let adapters = root["SPBluetoothDataType"] as? [[String: Any]] else { return nil }
        let connected = adapters.flatMap { $0["device_connected"] as? [[String: Any]] ?? [] }
            .flatMap(\.values).compactMap { $0 as? [String: Any] }
        for info in connected {
            guard (info["device_vendorID"] as? String)?.hasPrefix("0x004C") == true,
                  let number = info["device_productID"] as? String,
                  Int(number.dropFirst(2), radix: 16) == product else { continue }
            func level(_ part: String) -> Int? {
                guard let text = info["device_batteryLevel" + part] as? String,
                      let value = Int(text.prefix(while: \.isNumber)), value <= 100 else { return nil }
                return value
            }
            let charge = Self(left: level("Left"), right: level("Right"), box: level("Case"), single: level("Main"))
            if charge.lowest != nil { self = charge; return }
        }
        return nil
    }
}

/// Reports a low charge once at 20% and once more at 10%, until the pair has been charged.
struct LowChargeReminder {
    private var reported = 100

    mutating func isDue(_ level: Int?) -> Bool {
        guard let level else { return false }
        // The gap keeps a level that moves around the limit from repeating the reminder.
        if level > AirPodsCharge.low + 10 { reported = 100 }
        guard level <= AirPodsCharge.low else { return false }
        let step = level <= 10 ? 10 : AirPodsCharge.low
        defer { reported = min(reported, step) }
        return step < reported
    }
}

enum AirPodsModel: String {
    case regular = "AirPods", pro = "AirPods Pro", max = "AirPods Max"

    init?(product: Int) {
        switch product {
        case 0x2002, 0x200F, 0x2013, 0x2019, 0x201B: self = .regular
        case 0x200E, 0x2014, 0x2024, 0x2027: self = .pro
        case 0x200A, 0x201F: self = .max
        default:
            guard let model = Self.system(product: product) else { return nil }
            self = model
        }
    }

    /// macOS knows the models that are newer than the list above.
    static func system(product: Int) -> Self? {
        let tag = UTTagClass(rawValue: "public.bluetooth-vendor-product-id")
        guard let name = UTType(tag: "76:\(product)", tagClass: tag, conformingTo: nil)?.identifier,
              name.hasPrefix("com.apple.airpods") else { return nil }
        if name.hasPrefix("com.apple.airpods-pro") { return .pro }
        return name.hasPrefix("com.apple.airpods-max") ? .max : .regular
    }

    /// Core Audio describes a Bluetooth model as "2027 4c": the product and the vendor in hexadecimal.
    static func product(uid: String) -> Int? {
        let parts = uid.split(separator: " ")
        guard parts.count == 2, parts[1].lowercased() == "4c" else { return nil }
        return Int(parts[0], radix: 16)
    }
}

/// What macOS says about connected AirPods. Neither source needs a Bluetooth permission.
enum AirPodsSystem {
    /// The product number of the connected pair. The one that plays sound goes first.
    static func connected() -> Int? {
        let devices = AudioOutputs.objects(kAudioHardwarePropertyDefaultOutputDevice)
            + AudioOutputs.objects(kAudioHardwarePropertyDevices)
        return devices.lazy.compactMap(modelUID).compactMap(AirPodsModel.product(uid:))
            .first { AirPodsModel(product: $0) != nil }
    }

    private static func modelUID(_ device: AudioObjectID) -> String? {
        var property = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyModelUID, mScope: kAudioObjectPropertyScopeGlobal,
                                                  mElement: kAudioObjectPropertyElementMain)
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: uid))
        guard AudioObjectGetPropertyData(device, &property, 0, nil, &size, &uid) == noErr else { return nil }
        return uid?.takeRetainedValue() as String?
    }

    /// The only documented source with separate levels for the left one, the right one and the case.
    static func report() -> Data? {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json", "-timeout", "5"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }
}

/// Follows connected AirPods: Core Audio says when they come and go, the system report knows their charge.
@MainActor
final class AirPods: ObservableObject {
    struct Pair: Equatable {
        let model: AirPodsModel
        var charge: AirPodsCharge?
    }

    /// Appears once the first levels are known, so the notch changes only once for a new connection.
    @Published private(set) var pair: Pair?
    /// Called when a new pair and its charge are known, and when the charge gets low.
    var announce: () -> Void = {}
    var enabled = false {
        didSet {
            guard enabled != oldValue else { return }
            if enabled { listen() }
            // A pair that was already there is not news.
            update(announcing: false)
        }
    }

    private let connected: () -> Int?
    private let report: () -> Data?
    private let pace: TimeInterval
    private let queue = DispatchQueue(label: "Notchly.AirPods", qos: .utility)
    private var reminder = LowChargeReminder()
    private var change: DispatchWorkItem?
    private var timer: Timer?
    private var product: Int?
    private var session = 0
    private var listening = false

    /// The tests replace both sources and run faster than real time.
    init(connected: @escaping () -> Int? = AirPodsSystem.connected, report: @escaping () -> Data? = AirPodsSystem.report,
         pace: TimeInterval = 1) {
        self.connected = connected
        self.report = report
        self.pace = pace
    }

    private func listen() {
        guard !listening else { return }
        listening = true
        var devices = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &devices, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.devicesChanged() }
        }
    }

    func devicesChanged() {
        guard enabled else { return }
        change?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.update(announcing: true) }
        change = work
        // Wait longer before a pair counts as gone, so that a short dropout is not a new connection.
        DispatchQueue.main.asyncAfter(deadline: .now() + (connected() == nil ? 3 : 0.3) * pace, execute: work)
    }

    private func update(announcing: Bool) {
        let next = enabled ? connected() : nil
        guard next != product else { return }
        product = next
        session += 1
        timer?.invalidate()
        timer = nil
        if pair != nil { pair = nil }
        guard next != nil else { return }
        // The report can be a moment behind the connection.
        refresh(attempts: 6, announcing: announcing)
        let timer = Timer(timeInterval: 60 * pace, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 10 * pace
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func refresh(attempts: Int = 1, announcing: Bool = false) {
        guard let product else { return }
        let session = session, report = report
        queue.async { [weak self] in
            let charge = report().flatMap { AirPodsCharge(report: $0, product: product) }
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    self?.finish(charge, session: session, attempts: attempts, announcing: announcing)
                }
            }
        }
    }

    private func finish(_ charge: AirPodsCharge?, session: Int, attempts: Int, announcing: Bool) {
        guard session == self.session, let model = product.flatMap(AirPodsModel.init(product:)) else { return }
        if charge == nil, attempts > 1 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2 * pace) { [weak self] in
                guard let self, session == self.session else { return }
                refresh(attempts: attempts - 1, announcing: announcing)
            }
            return
        }
        let next = Pair(model: model, charge: charge ?? pair?.charge)
        if next != pair { pair = next }
        guard let charge else { return }
        // Asked for new connections too, so that a low charge isn't repeated a minute after its card.
        let isLow = reminder.isDue(charge.lowest)
        if announcing || isLow { announce() }
    }
}
