import Foundation
import CoreAudio

/// Core Audio output state. No capture, audio taps or recording.
enum AudioOutputs {
    struct Client: Equatable {
        let bundle: String
        let pid: pid_t
        /// Whether the process plays something.
        var active: Bool
        /// Whether it listens to a microphone.
        var recording = false
        var object:AudioObjectID = kAudioObjectUnknown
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

    /// The player needs only audible clients and callers, while the mixer
    /// also needs paused apps. Skip bundle and PID lookups for idle entries.
    static func clients(onlyRunning:Bool = false) -> [Client] {
        objects(kAudioHardwarePropertyProcessObjectList).compactMap { id in
            var prop = AudioObjectPropertyAddress(mSelector:kAudioProcessPropertyIsRunningOutput,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
            var flag: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(id, &prop, 0, nil, &size, &flag) == noErr else { return nil }
            var input: UInt32 = 0
            prop.mSelector = kAudioProcessPropertyIsRunningInput
            if AudioObjectGetPropertyData(id, &prop, 0, nil, &size, &input) != noErr { input = 0 }
            if onlyRunning && flag == 0 && input == 0 { return nil }
            prop.mSelector = kAudioProcessPropertyPID
            var pid: pid_t = 0
            guard AudioObjectGetPropertyData(id, &prop, 0, nil, &size, &pid) == noErr,
                  pid > 0, pid != getpid() else { return nil }
            prop.mSelector = kAudioProcessPropertyBundleID
            var bundle: Unmanaged<CFString>?
            size = UInt32(MemoryLayout.size(ofValue: bundle))
            guard AudioObjectGetPropertyData(id, &prop, 0, nil, &size, &bundle) == noErr,
                  let name = bundle?.takeRetainedValue() as String?, !name.isEmpty else { return nil }
            return Client(bundle: name, pid:pid,active:flag != 0,recording:input != 0,object:id)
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
    /// Parts of macOS that make sounds, and Notchly itself.
    private static let silent: Set<String> = ["com.apple.systemuiserver", "com.apple.notificationcenterui", "com.apple.controlcenter", "com.apple.finder",
                                              "com.apple.systemsoundserver", "com.apple.Siri", "ua.obriy.notch", "ua.obriy.notch.preview2"]
    /// Beginnings of the bundle IDs of apps that people talk in. Their sound is never music.
    private static let talks = ["com.hnc.Discord", "us.zoom.", "com.microsoft.teams", "com.apple.FaceTime", "com.apple.mobilephone", "com.skype.", "com.cisco.webex",
                                "Cisco-Systems.Spark", "com.tinyspeck.slackmacgap", "net.whatsapp.", "com.viber.", "org.whispersystems.signal", "com.teamspeak.", "info.mumble."]
    private(set) var previous = Set<String>()

    static func canPlayMusic(_ id: String) -> Bool {
        !silent.contains(id) && !talks.contains(where: id.hasPrefix)
    }

    /// The apps whose sound belongs in the player. An app that listens to the microphone is in a call,
    /// unless it already shows a video that plays beside the call.
    static func music(_ clients: [AudioOutputs.Client], watching: String? = nil) -> Set<String> {
        let calls = Set(clients.filter(\.recording).map { AudioOutputs.normalize($0.bundle) })
        return Set(clients.filter(\.active).map { AudioOutputs.normalize($0.bundle) }).filter { id in
            canPlayMusic(id) && (!calls.contains(id) || id == watching)
        }
    }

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

/// Event notifications still handle playback changes immediately. This is
/// the fallback when a client misses a notification or only metadata changes.
struct PlaybackCadence:Equatable {
    var visible = false
    var selected = false
    var playing = false
    var browser = false
    var saving = false
    var suspended = false
    var interval:TimeInterval? {
        if suspended { return nil }
        if visible { return saving ? 1:0.8 }
        if browser { return saving ? 1.8:1.2 }
        if playing { return saving ? 2.3:1.2 }
        if selected { return saving ? 3.6:2.0 }
        return saving ? 7.5:4.0
    }
    var tolerance:TimeInterval {
        min(1,(interval ?? 0)*(visible ? 0.12:0.22))
    }
}
