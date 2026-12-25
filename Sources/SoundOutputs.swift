import CoreAudio
import Foundation

/// The devices that can play the sound of this Mac, and the one that does.
@MainActor
final class SoundOutputs: ObservableObject {
    struct Device: Identifiable, Equatable, Sendable {
        let id: AudioObjectID
        let name: String
        let symbol: String
        let uid: String

        func resolved(in devices: [Self]) -> AudioObjectID? {
            if uid.isEmpty { return devices.first(where: { $0 == self })?.id }
            return devices.first(where: { $0.uid == uid })?.id
        }
    }
    @Published private(set) var devices: [Device] = []
    @Published private(set) var current: AudioObjectID?
    /// The picture of the device that plays, for the button of the player.
    var symbol: String { devices.first { $0.id == current }?.symbol ?? "hifispeaker.fill" }
    private let work = DispatchQueue(label: "obriy.outputs.list", qos: .userInitiated)
    private static let laptop = PowerSystem.level() != nil

    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var listener: AudioObjectPropertyListenerBlock?
    private var revision = 0

    init() {
        let changed: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async { [weak self] in self?.look() }
        }
        listener = changed
        for var address in [SoundDevice.all,SoundDevice.selected] {
            AudioObjectAddPropertyListenerBlock(system,&address,work,changed)
        }
        look()
    }

    deinit {
        if let listener {
            for var address in [SoundDevice.all,SoundDevice.selected] {
                AudioObjectRemovePropertyListenerBlock(system,&address,work,listener)
            }
        }
    }

    /// A slow Bluetooth device must not hold up the panel.
    func look() { refresh(selecting:nil) }

    func select(_ device: Device) { refresh(selecting:device) }

    private func refresh(selecting requested: Device?) {
        revision &+= 1
        work.async { [weak self, laptop = Self.laptop, version = revision] in
            if let requested, let target = requested.resolved(in:SoundDevice.outputs(laptop:laptop)) {
                SoundDevice.select(target)
            }
            // A rejected route or unplug must never leave a fictitious checkmark.
            let list = SoundDevice.outputs(laptop:laptop), currentID = SoundDevice.current()
            let now = list.contains { $0.id == currentID } ? currentID : nil
            DispatchQueue.main.async { [weak self] in
                guard let self, revision == version else { return }
                if list != devices { devices = list }
                if now != current { current = now }
            }
        }
    }
}

extension SoundDevice {
    static let all = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)

    static func select(_ device: AudioObjectID) {
        var address = selected, id = device
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &id)
    }

    /// What the sound settings of macOS list, the Mac's own speakers first.
    static func outputs(laptop: Bool) -> [SoundOutputs.Device] {
        func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
            AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        }
        func text(_ selector: AudioObjectPropertySelector, _ device: AudioObjectID) -> String? {
            read(address(selector), of: device, Unmanaged<CFString>?.none)??.takeRetainedValue() as String?
        }
        let out = kAudioObjectPropertyScopeOutput
        let found = AudioOutputs.objects(kAudioHardwarePropertyDevices).compactMap { id -> (own: Bool, device: SoundOutputs.Device)? in
            guard read(address(kAudioDevicePropertyDeviceCanBeDefaultDevice, out), of: id, UInt32(0)) == 1,
                  read(address(kAudioDevicePropertyIsHidden), of: id, UInt32(0)) != 1, let name = text(kAudioObjectPropertyName, id), !name.isEmpty else { return nil }
            let transport = read(address(kAudioDevicePropertyTransportType), of: id, UInt32(0)) ?? 0
            let source = read(address(kAudioDevicePropertyDataSource, out), of: id, UInt32(0)) ?? 0
            let product = text(kAudioDevicePropertyModelUID, id)?.split(separator: " ")
            let apple = product?.count == 2 && product?[1].lowercased() == "4c" ? product.flatMap { Int($0[0], radix: 16) } : nil
            return (transport == kAudioDeviceTransportTypeBuiltIn, .init(id: id, name: name, symbol: symbol(transport: transport, source: source, airpods: apple.flatMap(AirPodsModel.init(product:)), laptop: laptop), uid:text(kAudioDevicePropertyDeviceUID,id) ?? ""))
        }
        return found.sorted { $0.own != $1.own ? $0.own : $0.device.name.localizedStandardCompare($1.device.name) == .orderedAscending }.map(\.device)
    }

    static func symbol(transport: UInt32, source: UInt32, airpods: AirPodsModel?, laptop: Bool) -> String {
        switch airpods {
        case .regular: return "airpods"
        case .pro: return "airpodspro"
        case .max: return "airpodsmax"
        case nil: break
        }
        switch transport {
        // "hdpn": something is plugged into the headphone jack.
        case kAudioDeviceTransportTypeBuiltIn: return source == 0x6864_706E ? "headphones" : laptop ? "laptopcomputer" : "desktopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeThunderbolt: return "display"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: return "waveform"
        default: return "hifispeaker.fill"
        }
    }
}
