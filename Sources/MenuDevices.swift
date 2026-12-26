import Foundation
import CoreAudio
import CoreMediaIO

/// The macOS 27 visibility filter can also suppress system status capsules.
/// Only a confirmed microphone on its own can use the optional call indicator.
/// A camera or an inconclusive reading always needs the native controls.
/// This never opens a device, records audio or requests capture permission.
enum MenuDevices {
    enum Activity: Equatable { case idle, microphone, camera, unknown }

    /// One background reader per visibility session. Keep the hot (120 ms)
    /// indicator checks independent of the main actor and the Core Audio queue.
    actor Monitor {
        private lazy var changes = ClientChanges()
        private var inventory = InputInventory()

        func activity() -> Activity {
            let busy = cameraBusy()
            guard busy == false else {
                inventory = InputInventory()
                return MenuDevices.activity(camera: busy, input: .unknown)
            }
            let revision = changes.revision
            let result = inventory.read(revision: revision, now: .now,
                clients: { AudioOutputs.objects(kAudioHardwarePropertyProcessObjectList) },
                sample: MenuDevices.inputActivity)
            // A client appeared or disappeared during the check. Keep the
            // system controls until a coherent reading is available.
            return revision == changes.revision ? result : .unknown
        }
    }

    private final class ClientChanges: @unchecked Sendable {
        private let system = AudioObjectID(kAudioObjectSystemObject)
        private let queue = DispatchQueue(label: "Notchly.menu-inputs", qos: .utility)
        private let lock = NSLock()
        private var generation: UInt64 = 0
        private var listening = false
        private lazy var changed: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            self.lock.withLock { self.generation &+= 1 }
        }
        private var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                        mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var revision: UInt64? { listening ? lock.withLock { generation } : nil }

        init() {
            listening = AudioObjectAddPropertyListenerBlock(system, &address, queue, changed) == noErr
        }

        deinit {
            if listening { AudioObjectRemovePropertyListenerBlock(system, &address, queue, changed) }
        }
    }

    // Cache IDs only during a confirmed call. Camera discovery, all live
    // input flags, device attachments and indicator visibility stay fresh.
    struct InputInventory {
        private var last: (revision: UInt64, until: ContinuousClock.Instant, ids: [AudioObjectID])?

        mutating func read(revision: UInt64?, now: ContinuousClock.Instant,
                           clients: () -> [AudioObjectID], sample: ([AudioObjectID]) -> Activity) -> Activity {
            if let last, last.revision == revision, now < last.until {
                let latest = sample(last.ids)
                if latest == .microphone { return latest }
                self.last = nil
                if latest == .unknown { return latest }
                // Before returning idle, check for a new client even if its
                // property change has yet to reach the listener.
            }
            let ids = clients()
            let result = sample(ids)
            if let revision, result == .microphone {
                last = (revision, now + .seconds(3), ids)
            } else { last = nil }
            return result
        }
    }

    static func activity(camera: Bool?, input: @autoclosure () -> Activity) -> Activity {
        guard let camera else { return .unknown }
        return camera ? .camera : input()
    }

    private static func cameraBusy() -> Bool? {
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var property = CMIOObjectPropertyAddress(mSelector: UInt32(kCMIOHardwarePropertyDevices),
                                                  mScope: UInt32(kCMIOObjectPropertyScopeGlobal), mElement: 0)
        var size: UInt32 = 0, used: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &property, 0, nil, &size) == noErr else { return nil }
        guard size > 0 else { return false }
        let stride = MemoryLayout<CMIOObjectID>.stride
        guard Int(size).isMultiple(of: stride) else { return nil }
        var cameras = [CMIOObjectID](repeating: 0, count: Int(size) / stride)
        guard CMIOObjectGetPropertyData(system, &property, 0, nil, size, &used, &cameras) == noErr,
              used == size else { return nil }
        property.mSelector = UInt32(kCMIODevicePropertyDeviceIsRunningSomewhere)
        for camera in cameras {
            var flag: UInt32 = 0
            guard CMIOObjectHasProperty(camera, &property) else { return nil }
            guard CMIOObjectGetPropertyData(camera, &property, 0, nil, 4, &used, &flag) == noErr,
                  used == 4 else { return nil }
            if flag != 0 { return true }
        }
        return false
    }

    // On macOS 27 CoreSpeech can report an input stream for hours without
    // any attached input device. Only discount that exact case, and only if
    // every input device independently confirms that it is idle.
    private static func inputActivity(_ clients: [AudioObjectID]) -> Activity {
        inputActivity(clients,
                      running: { flag($0, kAudioProcessPropertyIsRunningInput) },
                      attached: { inputSize($0, kAudioProcessPropertyDevices) }, bundle: bundleID) {
            inputsIdle(AudioOutputs.objects(kAudioHardwarePropertyDevices),
                       streams: { inputSize($0, kAudioDevicePropertyStreams) },
                       running: { flag($0, kAudioDevicePropertyDeviceIsRunningSomewhere) })
        }
    }

    static func inputActivity(_ clients: [AudioObjectID], running: (AudioObjectID) -> Bool?,
                              attached: (AudioObjectID) -> UInt32?, bundle: (AudioObjectID) -> String?,
                              idle: () -> Bool) -> Activity {
        guard !clients.isEmpty else { return .unknown }
        var speech = false, microphone = false
        for id in clients {
            guard let active = running(id) else { return .unknown }
            guard active else { continue }
            guard let bytes = attached(id), Int(bytes).isMultiple(of: MemoryLayout<AudioObjectID>.stride) else { return .unknown }
            if bytes > 0 { microphone = true }
            else if isUnattachedSpeech(bytes: bytes, bundle: bundle(id)) { speech = true }
            else { return .unknown }
        }
        // CoreSpeech can be listed before a real client. Inspect all the clients
        // before treating that stream as evidence of an idle device.
        if microphone { return .microphone }
        return speech && !idle() ? .unknown : .idle
    }

    static func isUnattachedSpeech(bytes: UInt32?, bundle: @autoclosure () -> String?) -> Bool {
        bytes == 0 && bundle() == "com.apple.CoreSpeech"
    }

    static func inputsIdle(_ devices: [AudioObjectID], streams: (AudioObjectID) -> UInt32?,
                           running: (AudioObjectID) -> Bool?) -> Bool {
        var inputFound = false
        for device in devices {
            guard let bytes = streams(device) else { return false }
            if bytes == 0 { continue }
            guard running(device) == false else { return false }
            inputFound = true
        }
        return inputFound
    }

    private static func inputSize(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var property = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeInput, mElement: 0)
        var bytes: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &property, 0, nil, &bytes) == noErr ? bytes : nil
    }

    private static func flag(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Bool? {
        var property = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var size: UInt32 = 4, value: UInt32 = 0
        guard AudioObjectGetPropertyData(id, &property, 0, nil, &size, &value) == noErr, size == 4 else { return nil }
        return value != 0
    }

    private static func bundleID(_ id: AudioObjectID) -> String? {
        var property = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var bundle: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: bundle))
        guard AudioObjectGetPropertyData(id, &property, 0, nil, &size, &bundle) == noErr, let bundle else { return nil }
        return bundle.takeRetainedValue() as String
    }
}
