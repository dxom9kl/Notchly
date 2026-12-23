import Foundation
import CoreAudio
import CoreMediaIO

/// The macOS 27 visibility filter can also suppress system status capsules.
/// Suspend it while a camera or microphone is in use. Check device state and
/// distinguish the system speech service from a real input client.
/// This never opens a device, records audio or requests capture permission.
enum MenuDevices {
    static func busy() -> Bool { cameraBusy() || inputBusy() }

    private static func cameraBusy() -> Bool {
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var property = CMIOObjectPropertyAddress(mSelector: UInt32(kCMIOHardwarePropertyDevices),
                                                  mScope: UInt32(kCMIOObjectPropertyScopeGlobal), mElement: 0)
        var size: UInt32 = 0, used: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &property, 0, nil, &size) == noErr else { return true }
        guard size > 0 else { return false }
        let stride = MemoryLayout<CMIOObjectID>.stride
        var cameras = [CMIOObjectID](repeating: 0, count: Int(size) / stride)
        guard CMIOObjectGetPropertyData(system, &property, 0, nil, size, &used, &cameras) == noErr else { return true }
        property.mSelector = UInt32(kCMIODevicePropertyDeviceIsRunningSomewhere)
        for camera in cameras.prefix(Int(used) / stride) {
            var flag: UInt32 = 0
            guard CMIOObjectHasProperty(camera, &property) else { continue }
            if CMIOObjectGetPropertyData(camera, &property, 0, nil, 4, &used, &flag) != noErr || flag != 0 { return true }
        }
        return false
    }

    // On macOS 27 CoreSpeech can report an input stream for hours without
    // any attached input device. Only discount that exact case, and only if
    // every input device independently confirms that it is idle.
    private static func inputBusy() -> Bool {
        let clients = AudioOutputs.objects(kAudioHardwarePropertyProcessObjectList)
        guard !clients.isEmpty else { return true }
        for id in clients {
            guard let active = flag(id, kAudioProcessPropertyIsRunningInput) else { return true }
            guard active else { continue }
            let attached = inputSize(id, kAudioProcessPropertyDevices)
            guard isUnattachedSpeech(bytes: attached, bundle: bundleID(id)) else { return true }
            let devices = AudioOutputs.objects(kAudioHardwarePropertyDevices)
            guard inputsIdle(devices, streams: { inputSize($0, kAudioDevicePropertyStreams) },
                             running: { flag($0, kAudioDevicePropertyDeviceIsRunningSomewhere) }) else { return true }
        }
        return false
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
