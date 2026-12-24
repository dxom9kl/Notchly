import AppKit
import Combine

/// A session-only switch. macOS can revoke trust while an event is in flight.
/// Settings, sleep and a disabled port all take precedence over an earlier grant.
struct InputGate:Equatable {
    enum Signal {
        case settings(Bool),trusted(Bool),asleep(Bool),request(Bool),disabled
    }
    let preview:Bool
    private(set) var requested:Bool
    private(set) var trusted = false
    private(set) var settings = false
    private(set) var asleep = false
    private(set) var interrupted = false

    init(preview:Bool) {
        self.preview = preview
        requested = !preview
    }
    var pausesAccessibility:Bool { settings || asleep || !trusted }
    var open:Bool { requested && trusted && !settings && !asleep && !interrupted }
    mutating func receive(_ event:Signal) {
        switch event {
        case .settings(let value):
            // Revocation and re-grant can both happen between trust samples.
            // In Preview, leaving Settings must never re-arm an active port.
            if preview && value && requested {
                requested = false
                interrupted = true
            }
            settings = value
        case .trusted(let value):
            if trusted && !value { requested = false; interrupted = true }
            trusted = value
        case .asleep(let value): asleep = value
        case .disabled: requested = false; interrupted = true
        case .request(let value):
            guard !value || (trusted && !settings && !asleep) else { return }
            requested = value
            interrupted = false
        }
    }
}

/// Owns a single event tap. All input is handled off the UI thread. An OS
/// disable signal is terminal for this instance. Never check AX, talk to the
/// window server or synchronously dispatch from inside a tap callback.
final class InputPort:@unchecked Sendable {
    typealias Filter = (CGEventType,CGEvent)->Bool
    private let filter:Filter
    private let disabled:@MainActor ()->Void
    private let lock = NSLock()
    private var closed = false
    private var loop:CFRunLoop?
    var accepting:Bool { lock.withLock { !closed } }

    init?(name:String,mask:CGEventMask,disabled:@escaping @MainActor ()->Void,filter:@escaping Filter) {
        self.filter = filter
        self.disabled = disabled
        let handler:CGEventTapCallBack = { _,type,event,context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let port = Unmanaged<InputPort>.fromOpaque(context).takeUnretainedValue()
            if InputPort.ends(type) {
                port.stop(interrupted:true)
                return nil
            }
            guard port.accepting,port.filter(type,event),port.accepting else { return Unmanaged.passUnretained(event) }
            return nil
        }
        guard let tap = CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.defaultTap,
                                          eventsOfInterest:mask,callback:handler,userInfo:Unmanaged.passUnretained(self).toOpaque()) else { return nil }
        let thread = Thread { [self] in
            defer { CFMachPortInvalidate(tap) }
            guard let source = CFMachPortCreateRunLoopSource(nil,tap,0),let current = CFRunLoopGetCurrent() else {
                stop(interrupted:true)
                return
            }
            CFRunLoopAddSource(current,source,.commonModes)
            defer { CFRunLoopRemoveSource(current,source,.commonModes) }
            let run = lock.withLock {
                guard !closed else { return false }
                loop = current
                return true
            }
            // Invalidation can remove the source without waking a sleeping
            // run loop or delivering a tap-disabled event. Bound that wait
            // only while a tap is active. Normal stop() still wakes it now.
            // Check local CF state here, outside the input callback.
            if run {
                while accepting && CFMachPortIsValid(tap) && CFRunLoopSourceIsValid(source) {
                    let reason = CFRunLoopRunInMode(.defaultMode,1,false)
                    if reason == .stopped || reason == .finished { break }
                }
            }
            stop(interrupted:true)
            lock.withLock { loop = nil }
        }
        thread.name = name
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    static func ends(_ type:CGEventType) -> Bool {
        type == .tapDisabledByTimeout || type == .tapDisabledByUserInput
    }
    func stop(interrupted:Bool = false) {
        let result:(Bool,CFRunLoop?) = lock.withLock {
            guard !closed else { return (false,nil) }
            closed = true
            return (true,loop)
        }
        guard result.0 else { return }
        if let current = result.1 {
            // The block also covers stop() between setting loop and entering Run().
            CFRunLoopPerformBlock(current,CFRunLoopMode.defaultMode.rawValue) { CFRunLoopStop(CFRunLoopGetCurrent()) }
            CFRunLoopWakeUp(current)
        }
        if interrupted { DispatchQueue.main.async { [disabled] in disabled() } }
    }
}

@MainActor
final class InputSafety:ObservableObject {
    static let willOpenSettings = Notification.Name("NotchlyWillOpenSystemSettings")
    private static let settingsIdentifier = "com.apple.systempreferences"
    @Published private(set) var gate:InputGate
    private var observers = Set<AnyCancellable>()
    private var returnTask:Task<Void,Never>?
    var recheck:()->Void = {}
    var onChange:(InputGate)->Void = { _ in }

    init(preview:Bool) { gate = .init(preview:preview) }
    private static var settingsRunning:Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier:settingsIdentifier).contains { !$0.isTerminated }
    }

    func start() {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        let center = NotificationCenter.default
        // Deactivate before our guide opens Settings and whenever Settings is
        // launched independently. Keep both ports closed even if focus moves.
        center.publisher(for:Self.willOpenSettings).sink { [weak self] _ in
            self?.pauseForSettings()
        }.store(in:&observers)
        for name in [NSWorkspace.willLaunchApplicationNotification,NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification,NSWorkspace.didTerminateApplicationNotification] {
            workspace.publisher(for:name).sink { [weak self] note in
                guard let self,let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.bundleIdentifier == Self.settingsIdentifier else { return }
                if name == NSWorkspace.didTerminateApplicationNotification { self.resumeLater() }
                else { self.pauseForSettings() }
            }.store(in:&observers)
        }
        send(.settings(Self.settingsRunning))
        send(.trusted(AXIsProcessTrusted()))
    }
    private func pauseForSettings() {
        send(.settings(true))
        resumeLater()
    }
    private func resumeLater() {
        returnTask?.cancel()
        returnTask = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(875)) } catch { return }
            guard let self,!Self.settingsRunning else { return }
            self.check()
        }
    }
    func check() {
        let running = Self.settingsRunning
        if running { send(.settings(true)) }
        send(.trusted(AXIsProcessTrusted()))
        recheck()
        if !running { send(.settings(false)) }
    }
    func setEnabled(_ value:Bool) {
        if value { check() }
        send(.request(value))
    }
    func send(_ event:InputGate.Signal) {
        var next = gate
        next.receive(event)
        guard next != gate else { return }
        gate = next
        onChange(next)
    }
    func stop() {
        returnTask?.cancel()
        observers.removeAll()
        send(.request(false))
        onChange = { _ in }
        recheck = {}
    }
}
