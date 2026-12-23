import Foundation
import CoreAudio
import CoreMediaIO

/// The macOS 27 visibility filter can also suppress system status capsules.
/// Suspend it while a camera or microphone is in use. Only read busy flags.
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

    private static func inputBusy() -> Bool {
        var property = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyIsRunningInput,
                                                  mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 4
        for id in AudioOutputs.objects(kAudioHardwarePropertyProcessObjectList) {
            var flag: UInt32 = 0
            if AudioObjectGetPropertyData(id, &property, 0, nil, &size, &flag) == noErr, flag != 0 { return true }
        }
        return false
    }
}
