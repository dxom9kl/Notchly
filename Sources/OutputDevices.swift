import Foundation
import CoreAudio

/// Core Audio output state. No capture, audio taps or recording.
enum AudioOutputs {
    struct Client: Equatable {
        let bundle: String
        let pid: pid_t
        var active: Bool
    }

    static func objects(_ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var property = AudioObjectPropertyAddress(mSelector:selector, mScope:kAudioObjectPropertyScopeGlobal, mElement:kAudioObjectPropertyElementMain)
        var bytes: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &bytes) == noErr, bytes > 0 else { return [] }
        let stride = MemoryLayout<AudioObjectID>.stride
        var ids = [AudioObjectID](repeating:0, count:Int(bytes)/stride)
        guard AudioObjectGetPropertyData(system, &property, 0, nil, &bytes, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(bytes)/stride))
    }

    static func clients() -> [Client] {
        objects(kAudioHardwarePropertyProcessObjectList).compactMap { id in
            var prop = AudioObjectPropertyAddress(mSelector:kAudioProcessPropertyIsRunningOutput,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
            var flag: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(id, &prop, 0, nil, &size, &flag) == noErr else { return nil }
            prop.mSelector = kAudioProcessPropertyPID
            var pid: pid_t = 0
            guard AudioObjectGetPropertyData(id, &prop, 0, nil, &size, &pid) == noErr,
                  pid > 0, pid != getpid() else { return nil }
            prop.mSelector = kAudioProcessPropertyBundleID
            var bundle: Unmanaged<CFString>?
            size = UInt32(MemoryLayout.size(ofValue: bundle))
            guard AudioObjectGetPropertyData(id, &prop, 0, nil, &size, &bundle) == noErr,
                  let name = bundle?.takeRetainedValue() as String?, !name.isEmpty else { return nil }
            return Client(bundle: name, pid: pid, active: flag != 0)
        }
    }

    static func normalize(_ id: String) -> String {
        if id.hasPrefix("com.google.Chrome") { return "com.google.Chrome" }
        if id.hasPrefix("com.apple.Safari") || id.hasPrefix("com.apple.WebKit.") { return "com.apple.Safari" }
        if id.hasPrefix("com.spotify.client") { return "com.spotify.client" }
        if id.hasPrefix("com.apple.Music") { return "com.apple.Music" }
        return id
    }
}

/// Prefer the newest session, including a background tab, without switching
/// back and forth every time the foreground application changes.
struct SourceSelection {
    static let browsers: Set<String> = ["com.google.Chrome","com.apple.Safari"]
    static let supported: Set<String> = browsers.union(["com.spotify.client","com.apple.Music"])
    private(set) var previous = Set<String>()

    mutating func choose(active: Set<String>, front: String?, current: String?) -> String? {
        defer { previous = active }
        let known = active.intersection(Self.supported)
        let candidates = known.isEmpty ? active : known
        let new = candidates.subtracting(previous)
        if let front, new.contains(front) { return front }
        if let fresh = new.sorted().first { return fresh }
        if let current, candidates.contains(current) { return current }
        if let front, candidates.contains(front) { return front }
        return candidates.sorted().first
    }
}
