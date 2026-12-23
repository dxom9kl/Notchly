import AppKit
import ObjectiveC

enum LightSource: Equatable {
    case display, keyboard
}

enum MediaCommand: Equatable {
    case playPause, previous, next

    init?(code: Int) {
        switch code {
        case Int(NX_KEYTYPE_PLAY): self = .playPause
        case Int(NX_KEYTYPE_NEXT), Int(NX_KEYTYPE_FAST): self = .next
        case Int(NX_KEYTYPE_PREVIOUS), Int(NX_KEYTYPE_REWIND): self = .previous
        default: return nil
        }
    }
}

struct LightKey: Equatable {
    enum Direction { case up, down, toggle }
    let source: LightSource
    let direction: Direction

    init?(code: Int) {
        switch code {
        case Int(NX_KEYTYPE_BRIGHTNESS_UP): source = .display; direction = .up
        case Int(NX_KEYTYPE_BRIGHTNESS_DOWN): source = .display; direction = .down
        case Int(NX_KEYTYPE_ILLUMINATION_UP): source = .keyboard; direction = .up
        case Int(NX_KEYTYPE_ILLUMINATION_DOWN): source = .keyboard; direction = .down
        case Int(NX_KEYTYPE_ILLUMINATION_TOGGLE): source = .keyboard; direction = .toggle
        default: return nil
        }
    }

    func target(from current: Float, previous: Float, fine: Bool) -> Float {
        if direction == .toggle { return current > 0 ? 0 : previous > 0 ? min(previous, 1) : 0.5 }
        let steps: Float = fine ? 64 : 16
        let raw = current * steps
        let next = direction == .up ? (raw + 0.01).rounded(.down) + 1 : (raw - 0.01).rounded(.up) - 1
        return min(1, max(0, next / steps))
    }
}

/// Keep all private symbols optional. These controls only run on a built-in
/// display and keyboard. No ambient light, auto-brightness or idle setting changes.
@MainActor
final class Brightness {
    struct Endpoint {
        var read: () -> Float?
        var set: (Float) -> Bool
        var listen: (@escaping () -> Void) -> (() -> Void)?
    }

    private final class Device {
        let endpoint: Endpoint
        var value: Float
        var lastLit: Float
        var ignoreUntil: TimeInterval
        var release: (() -> Void)?
        var acceptsKeys = true

        init?(_ endpoint: Endpoint?) {
            guard let endpoint, let value = endpoint.read(), (0...1).contains(value) else { return nil }
            self.endpoint = endpoint
            self.value = value
            lastLit = value
            ignoreUntil = ProcessInfo.processInfo.systemUptime + 0.6
        }
    }

    private var display: Device?, keyboard: Device?
    private var enabled: (Bool, Bool) = (false, false)
    private let make: (LightSource) -> Endpoint?
    var changed: (LightSource, Int) -> Void = { _, _ in }
    var available: () -> Void = {}
    var displayKeys: Bool { display?.acceptsKeys == true }
    var keyboardKeys: Bool { keyboard?.acceptsKeys == true }

    init(make: ((LightSource) -> Endpoint?)? = nil) {
        self.make = make ?? { $0 == .display ? DisplayLight.endpoint() : KeyboardLight.endpoint() }
    }

    func configure(display: Bool, keyboard: Bool, force: Bool = false) {
        guard force || enabled != (display, keyboard) else { return }
        self.display?.release?()
        self.keyboard?.release?()
        enabled = (display, keyboard)
        self.display = display ? Device(make(.display)) : nil
        self.keyboard = keyboard ? Device(make(.keyboard)) : nil
        listen(.display, self.display)
        listen(.keyboard, self.keyboard)
        available()
    }

    func reconnect() {
        if enabled != (false, false) { configure(display: enabled.0, keyboard: enabled.1, force: true) }
    }

    private func listen(_ source: LightSource, _ device: Device?) {
        guard let device else { return }
        device.release = device.endpoint.listen { [weak self, weak device] in
            DispatchQueue.main.async {
                guard let self, let device else { return }
                self.observe(source, device)
            }
        }
    }

    private func observe(_ source: LightSource, _ device: Device) {
        let now = ProcessInfo.processInfo.systemUptime
        guard let value = device.endpoint.read(), (0...1).contains(value) else { return }
        guard now >= device.ignoreUntil else { return }
        // Nobody announces this: the light sensor and an idle keyboard change it all day.
        device.value = value
        if value > 0 { device.lastLit = value }
    }

    /// Only a dedicated brightness key can write a value. Previews never call this.
    func press(_ key: LightKey, fine: Bool) {
        guard let device = key.source == .display ? display : keyboard, device.acceptsKeys else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard let read = device.endpoint.read(), (0...1).contains(read) else {
            device.acceptsKeys = false
            available()
            return
        }
        let current = now < device.ignoreUntil ? device.value : read
        let target = key.target(from: current, previous: device.lastLit, fine: fine)
        guard device.endpoint.set(target) else {
            device.acceptsKeys = false
            available()
            return
        }
        if current > 0 { device.lastLit = current }
        device.value = target
        device.ignoreUntil = now + 0.22
        changed(key.source, Int((target * 100).rounded()))
    }
}

private enum DisplayLight {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetValue = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias Able = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias Change = @convention(c) (UnsafeRawPointer?, CGDirectDisplayID, CFString?, Double) -> Void
    private typealias Subscribe = @convention(c) (CGDirectDisplayID, UnsafeRawPointer, Change) -> Int32
    private typealias Cancel = @convention(c) (CGDirectDisplayID, UnsafeRawPointer) -> Int32
    private static let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LOCAL | RTLD_LAZY)
    private static let notification = Notification.Name("Notchly.DisplayLightChanged")

    @MainActor static func endpoint() -> Brightness.Endpoint? {
        let screens = NSScreen.screens.compactMap { ($0.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value }
        guard let id = screens.first(where: { CGDisplayIsBuiltin($0) != 0 && CGDisplayIsActive($0) != 0 }),
              let library, let getter = dlsym(library, "DisplayServicesGetBrightness"),
              let setter = dlsym(library, "DisplayServicesSetBrightness") else { return nil }
        // Reference presets lock the brightness. Then the keys stay with macOS.
        if let able = dlsym(library, "DisplayServicesCanChangeBrightness"), !unsafeBitCast(able, to: Able.self)(id) { return nil }
        let get = unsafeBitCast(getter, to: Get.self)
        let set = unsafeBitCast(setter, to: SetValue.self)
        return .init(read: {
            var value: Float = 0
            return get(id, &value) == 0 ? value : nil
        }, set: { set(id, $0) == 0 }, listen: { callback in
            guard let start = dlsym(library, "DisplayServicesRegisterForBrightnessChangeNotifications"),
                  let stop = dlsym(library, "DisplayServicesUnregisterForBrightnessChangeNotifications") else { return nil }
            let subscribe = unsafeBitCast(start, to: Subscribe.self)
            let cancel = unsafeBitCast(stop, to: Cancel.self)
            // Never dereference the cookie in a potentially late callback.
            let center = NotificationCenter.default
            let cookie = UnsafeRawPointer(Unmanaged.passUnretained(center).toOpaque())
            guard subscribe(id, cookie, { _, _, _, _ in
                NotificationCenter.default.post(name: DisplayLight.notification, object: nil)
            }) == 0 else { return nil }
            let token = center.addObserver(forName: notification, object: nil, queue: nil) { _ in callback() }
            return {
                center.removeObserver(token)
                _ = cancel(id, cookie)
            }
        })
    }
}

private enum KeyboardLight {
    private static let library = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LOCAL | RTLD_LAZY)
    @objc private protocol Client {
        func copyKeyboardBacklightIDs() -> [NSNumber]?
        @objc(isKeyboardBuiltIn:) func builtIn(_ id: UInt64) -> Bool
        @objc(brightnessForKeyboard:) func value(_ id: UInt64) -> Float
        @objc(setBrightness:forKeyboard:) func set(_ value: Float, for id: UInt64) -> Bool
        @objc(registerNotificationForKeys:keyboardID:block:)
        func listen(_ keys: [String], id: UInt64, block: @escaping (Any?) -> Void)
        @objc(unregisterKeyboardNotificationBlock) func cancel()
    }

    @MainActor static func endpoint() -> Brightness.Endpoint? {
        guard library != nil, let type = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return nil }
        // Do not dispatch through a selector if Apple has changed its ABI.
        // ObjC BOOL is a signed char on Intel and a C bool on Apple silicon.
        #if arch(x86_64)
        let bool = "c"
        #else
        let bool = "B"
        #endif
        let signatures = ["copyKeyboardBacklightIDs": "@@:", "isKeyboardBuiltIn:": bool + "@:Q",
                          "brightnessForKeyboard:": "f@:Q", "setBrightness:forKeyboard:": bool + "@:fQ",
                          "registerNotificationForKeys:keyboardID:block:": "v@:@Q@?",
                          "unregisterKeyboardNotificationBlock": "v@:"]
        for (name, encoding) in signatures {
            guard let method = class_getInstanceMethod(type, NSSelectorFromString(name)),
                  let format = method_getTypeEncoding(method),
                  String(cString: format).filter({ !$0.isNumber }) == encoding else { return nil }
        }
        let client = unsafeBitCast(type.init(), to: Client.self)
        guard let id = client.copyKeyboardBacklightIDs()?.map(\.uint64Value).first(where: client.builtIn) else { return nil }
        return .init(read: { client.value(id) }, set: { client.set($0, for: id) }, listen: { callback in
            client.listen(["KeyboardBacklightBrightness"], id: id) { _ in callback() }
            return { client.cancel() }
        })
    }
}
