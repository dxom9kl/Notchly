import AppKit
import AudioToolbox
import CoreAudio

/// How loud the Mac is.
struct VolumeLevel: Equatable {
    var share: Double
    var muted = false

    var percent: Int { muted ? 0 : Int((share * 100).rounded()) }

    var symbol: String {
        if percent == 0 { return "speaker.slash.fill" }
        return percent < 34 ? "speaker.wave.1.fill" : percent < 67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }

    /// macOS has 16 steps, or 64 with Option and Shift. Every step ends on a mark of that scale.
    func stepped(up: Bool, fine: Bool) -> VolumeLevel {
        let marks = fine ? 64.0 : 16.0, place = share * marks
        let next = up ? (place + 0.01).rounded(.down) + 1 : (place - 0.01).rounded(.up) - 1
        return VolumeLevel(share: min(1, max(0, next / marks)))
    }
}

/// The keys on the keyboard that change the volume. macOS sends them as system events with everything packed into one number.
enum VolumeKey: Equatable {
    case up, down, mute

    /// Nil for all other keys, like the ones for brightness and playback.
    static func read(_ data: Int) -> (key: VolumeKey, pressed: Bool)? {
        let key: VolumeKey
        switch data >> 16 & 0xFFFF {
        case Int(NX_KEYTYPE_SOUND_UP): key = .up
        case Int(NX_KEYTYPE_SOUND_DOWN): key = .down
        case Int(NX_KEYTYPE_MUTE): key = .mute
        default: return nil
        }
        return (key, data >> 8 & 0xFF == 0x0A)
    }
}

/// The device that plays the sound. Only its volume is read and changed, never the sound.
enum SoundDevice {
    static let volume = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
    static let mute = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
    static let selected = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func read<T>(_ address: AudioObjectPropertyAddress, of object: AudioObjectID, _ start: T) -> T? {
        var address = address, value = start, size = UInt32(MemoryLayout<T>.size)
        let answer = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
        return answer == noErr ? value : nil
    }

    private static func settable(_ address: AudioObjectPropertyAddress, of object: AudioObjectID) -> Bool {
        var address = address, answer: DarwinBoolean = false
        return AudioObjectHasProperty(object, &address) && AudioObjectIsPropertySettable(object, &address, &answer) == noErr && answer.boolValue
    }

    static func current() -> AudioObjectID? {
        read(selected, of: AudioObjectID(kAudioObjectSystemObject), AudioObjectID(kAudioObjectUnknown)).flatMap { $0 == kAudioObjectUnknown ? nil : $0 }
    }

    /// Nil for devices without a volume of their own, like many displays.
    static func level(of device: AudioObjectID) -> VolumeLevel? {
        guard let share = read(volume, of: device, Float32(0)), share.isFinite else { return nil }
        return VolumeLevel(share: min(1, max(0, Double(share))), muted: read(mute, of: device, UInt32(0)) == 1)
    }

    static func canChange(_ device: AudioObjectID) -> Bool { settable(volume, of: device) }
    static func canMute(_ device: AudioObjectID) -> Bool { settable(mute, of: device) }

    static func set(_ level: VolumeLevel, of device: AudioObjectID) {
        var address = volume, share = Float32(level.share)
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &share)
        guard canMute(device) else { return }
        var silent: UInt32 = level.muted ? 1 : 0
        address = mute
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &silent)
    }
}

/// One shared tap, restricted to system-defined events. No ordinary keys or
/// text are observed. Never wait for the UI or a hardware read on this thread.
final class VolumeKeys: @unchecked Sendable {
    /// What Notchly can do with the device now.
    struct Wanted: Equatable {
        var steps = false, mute = false
        var display = false, keyboard = false, transport = false

        func accepts(_ action:Action) -> Bool {
            switch action {
            case .sound(let key): return key == .mute ? mute:steps
            case .light(let key): return key.source == .display ? display:keyboard
            case .transport: return transport
            }
        }
    }
    enum Action: Equatable {
        case sound(VolumeKey), light(LightKey), transport(MediaCommand)
    }
    struct Press {
        let action: Action, pressed: Bool, fine: Bool, shift: Bool, repeated: Bool

        // Keep the entire press (including key-up) away from the system HUD.
        // Only incremental adjustments may repeat while the key is held.
        var delivers:Bool {
            guard pressed && repeated else { return true }
            switch action {
            case .sound(let key): return key != .mute
            case .light(let key): return key.direction != .toggle
            case .transport: return false
            }
        }

        var consumes: Bool {
            if case .transport = action { return false }
            return true
        }
    }

    private let lock = NSLock()
    private var wanted = Wanted()
    private let tell: @MainActor (Press) -> Void
    private var tap: CFMachPort?
    private var loop: CFRunLoop?

    /// Nil without the permission.
    init?(_ tell: @escaping @MainActor (Press) -> Void) {
        self.tell = tell
        guard AXIsProcessTrusted() else { return nil }
        let handler: CGEventTapCallBack = { _, type, event, info in
            guard let info, Unmanaged<VolumeKeys>.fromOpaque(info).takeUnretainedValue().takes(type, event) else { return Unmanaged.passUnretained(event) }
            return nil
        }
        // Only system events: letters and other keys never come here.
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: 1 << 14,
                                callback: handler, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap else { return nil }
        let thread = Thread { [self] in
            lock.withLock { loop = CFRunLoopGetCurrent() }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
            CFRunLoopRun()
        }
        thread.name = "obriy.volume.keys"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func want(_ new: Wanted) { lock.withLock { wanted = new } }

    var active:Bool { tap.map { CGEvent.tapIsEnabled(tap:$0) } ?? false }

    /// The thread keeps this object until it has ended.
    func stop() {
        want(.init())
        if let tap { CFMachPortInvalidate(tap) }
        lock.withLock { loop.map(CFRunLoopStop) }
    }

    /// Whether macOS doesn't get this event.
    private func takes(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if type == .tapDisabledByTimeout, let tap, AXIsProcessTrusted() {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return false
        }
        guard event.type.rawValue == 14, let subtype = CGEventField(rawValue: 99), let data = CGEventField(rawValue: 149),
              event.getIntegerValueField(subtype) == 8,
              let press = Self.route(Int(event.getIntegerValueField(data)), flags: event.flags,
                                     wanted: lock.withLock({ wanted })) else { return false }
        if press.delivers {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.lock.withLock({ self.wanted.accepts(press.action) }),
                      self.active, AXIsProcessTrusted() else { return }
                self.tell(press)
            }
        }
        return press.consumes
    }

    static func route(_ data: Int, flags: CGEventFlags, wanted: Wanted) -> Press? {
        let option = flags.contains(.maskAlternate), shift = flags.contains(.maskShift)
        let code = data >> 16 & 0xFFFF, phase = data >> 8 & 0xFF
        // Option alone opens System Settings. Leave display shortcuts intact.
        guard (phase == 0x0A || phase == 0x0B), (!option || shift),
              !flags.contains(.maskControl), !flags.contains(.maskCommand) else { return nil }
        let action: Action
        if let (key, _) = VolumeKey.read(data) {
            action = .sound(key)
        } else if let key = LightKey(code: code) {
            action = .light(key)
        } else if phase == 0x0A, data & 1 == 0, let key = MediaCommand(code: code) {
            action = .transport(key)
        } else { return nil }
        guard wanted.accepts(action) else { return nil }
        return Press(action: action, pressed: phase == 0x0A, fine: option, shift: shift, repeated:data & 1 != 0)
    }
}

/// Tells when the volume changes. With the Accessibility permission it also takes the volume keys over,
/// because macOS would show its own indicator beside the one in the notch.
@MainActor
final class Volume {
    var announce: (VolumeLevel) -> Void = { _ in }
    var transport: (MediaCommand) -> Void = { _ in }
    let brightness = Brightness()
    private var indicators = (display: false, keyboard: false, transport: false)
    /// Leave control to macOS while this login session is inactive.
    var rests = false { didSet { wantKeys() } }
    var enabled = false {
        didSet {
            guard enabled != oldValue else { return }
            if watchedByDock { takeKeys() }
            else if enabled { start() } else { stop() }
        }
    }
    // Watching a tile alone must never take over volume keys.
    var watchedByDock = false {
        didSet {
            guard watchedByDock != oldValue, !enabled else { return }
            if watchedByDock { start() } else { stop() }
        }
    }
    var observed: (VolumeLevel?) -> Void = { _ in }
    var output: VolumeLevel? { level }
    func setOutput(_ new:VolumeLevel) {
        guard (0...1).contains(new.share), let device = device ?? SoundDevice.current(), SoundDevice.canChange(device) else { return }
        level = new
        settle(after:0.18)
        work.async { SoundDevice.set(new,of:device) }
    }
    private var device: AudioObjectID?
    private var level: VolumeLevel? { didSet { if level != oldValue { observed(level) } } }
    private var keys: VolumeKeys?
    /// The device answers a moment after a key. Until then its old values don't count.
    private var quietUntil:TimeInterval = 0
    private var refresh:Task<Void,Never>?
    private func settle(after interval:TimeInterval) {
        quietUntil = ProcessInfo.processInfo.systemUptime+interval
        refresh?.cancel()
        refresh = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(interval)) } catch { return }
            self?.quietUntil = 0
            self?.look()
        }
    }
    private let work = DispatchQueue(label: "obriy.volume", qos: .userInteractive)
    // Functions instead of blocks: Core Audio recognizes a function again when it has to be removed.
    private static let changed: AudioObjectPropertyListenerProc = { _, _, _, info in
        tell(info) { $0.look() }
        return noErr
    }
    private static let switched: AudioObjectPropertyListenerProc = { _, _, _, info in
        tell(info) { $0.follow() }
        return noErr
    }
    private nonisolated static func tell(_ info: UnsafeMutableRawPointer?, _ news: @escaping @MainActor (Volume) -> Void) {
        guard let info else { return }
        let volume = Unmanaged<Volume>.fromOpaque(info).takeUnretainedValue()
        DispatchQueue.main.async { news(volume) }
    }
    private var me: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }

    func configureIndicators(display: Bool, keyboard: Bool, transport: Bool) {
        guard indicators != (display, keyboard, transport) else { return }
        let lightsChanged = (indicators.display, indicators.keyboard) != (display, keyboard)
        indicators = (display, keyboard, transport)
        if lightsChanged {
            brightness.available = { [weak self] in self?.takeKeys() }
            brightness.configure(display: display, keyboard: keyboard)
        } else { takeKeys() }
    }

    private func start() {
        var address = SoundDevice.selected
        AudioObjectAddPropertyListener(AudioObjectID(kAudioObjectSystemObject), &address, Self.switched, me)
        follow()
        takeKeys()
    }

    private func stop() {
        var address = SoundDevice.selected
        AudioObjectRemovePropertyListener(AudioObjectID(kAudioObjectSystemObject), &address, Self.switched, me)
        listen(false)
        refresh?.cancel()
        quietUntil = 0
        device = nil
        level = nil
        takeKeys()
    }

    private func listen(_ on: Bool) {
        guard let device else { return }
        for var address in [SoundDevice.volume, SoundDevice.mute] {
            if on { AudioObjectAddPropertyListener(device, &address, Self.changed, me) }
            else { AudioObjectRemovePropertyListener(device, &address, Self.changed, me) }
        }
    }

    /// Another device has its own volume. That is no news.
    private func follow() {
        guard enabled || watchedByDock else { return }
        listen(false)
        device = SoundDevice.current()
        level = device.flatMap(SoundDevice.level)
        refresh?.cancel()
        quietUntil = 0
        listen(true)
        wantKeys()
    }

    private func look() {
        guard ProcessInfo.processInfo.systemUptime >= quietUntil,
              let device, let now = SoundDevice.level(of:device) else { return }
        sync(now)
        if enabled && (keys?.active != true || !AXIsProcessTrusted()) { takeKeys() }
    }

    // Core Audio also reports the slider, Bluetooth, Siri and keys left to
    // macOS. Update the live tile only. The handled key is the single HUD source.
    func sync(_ now:VolumeLevel) {
        if (0...1).contains(now.share), now != level { level = now }
    }

    func takeKeys() {
        guard (enabled || brightness.displayKeys || brightness.keyboardKeys || indicators.transport), AXIsProcessTrusted() else {
            keys?.stop()
            keys = nil
            return
        }
        if keys?.active == true { wantKeys(); return }
        keys?.stop()
        keys = VolumeKeys { [weak self] press in
            guard let self, !self.rests else { return }
            switch press.action {
            case .sound(let key):
                guard self.enabled else { return }
                if press.pressed { self.change(key, fine: press.fine) }
                else if key != .mute { Self.pop(shift: press.shift && !press.fine) }
            case .light(let key):
                if press.pressed { self.brightness.press(key, fine: press.fine) }
            case .transport(let key):
                if self.indicators.transport { self.transport(key) }
            }
        }
        wantKeys()
    }

    /// Displays without a volume of their own leave the keys to macOS.
    private func wantKeys() {
        var wanted = VolumeKeys.Wanted()
        if !rests {
            if enabled, let device, level != nil {
                wanted.steps = SoundDevice.canChange(device)
                wanted.mute = SoundDevice.canMute(device)
            }
            wanted.display = brightness.displayKeys
            wanted.keyboard = brightness.keyboardKeys
            wanted.transport = indicators.transport
        }
        keys?.want(wanted)
    }

    private func change(_ key: VolumeKey, fine: Bool) {
        guard let device, let old = ProcessInfo.processInfo.systemUptime < quietUntil ? level : SoundDevice.level(of: device) else { return }
        var new = old
        if key == .mute { new.muted.toggle() } else { new = old.stepped(up: key == .up, fine: fine) }
        level = new
        settle(after:0.35)
        work.async { SoundDevice.set(new, of: device) }
        announce(new)
    }

    /// The sound that macOS makes after a key if people want it. Shift does the opposite of the setting.
    private static func pop(shift: Bool) {
        let wanted = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["com.apple.sound.beep.feedback"] as? Int == 1
        guard wanted != shift else { return }
        sound?.stop()
        sound?.play()
    }
    private static let sound = NSSound(contentsOfFile: "/System/Library/LoginPlugins/BezelServices.loginPlugin/Contents/Resources/volume.aiff", byReference: true)
}
