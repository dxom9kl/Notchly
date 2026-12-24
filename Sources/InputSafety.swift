import AppKit
import Combine

/// A session-only switch. macOS can revoke trust while an event is in flight.
/// Settings, sleep and a disabled port all take precedence over an earlier grant.
struct InputGate:Equatable {
    enum Signal {
        case settings(Bool),trusted(Bool),asleep(Bool),request(Bool),disabled
    }
    private(set) var requested = false
    private(set) var trusted = false
    private(set) var settings = false
    private(set) var asleep = false
    private(set) var interrupted = false

    var pausesAccessibility:Bool { settings || asleep || !trusted }
    var open:Bool { requested && trusted && !settings && !asleep && !interrupted }
    mutating func receive(_ event:Signal) {
        switch event {
        case .settings(let value):
            // Revocation and re-grant can both happen between trust samples.
            // Leaving Settings must never re-arm an active port.
            if value && requested {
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

/// Lets the keys come back with the next start and after System Settings, but only for people who want that.
/// After a crash or a forced restart they stay with macOS, because nobody knows whether they were the reason.
struct InputMemory {
    private static let wish = "input.systemKeys.keep",held = "input.systemKeys.held"
    let defaults:UserDefaults
    var keeps:Bool {
        get { defaults.bool(forKey:Self.wish) }
        nonmutating set { defaults.set(newValue,forKey:Self.wish) }
    }
    /// Says whether this start may take the keys.
    func begin() -> Bool {
        if defaults.bool(forKey:Self.held) {
            keeps = false
            note(false)
        }
        return keeps
    }
    func note(_ open:Bool) { defaults.set(open,forKey:Self.held) }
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
    @Published private(set) var gate = InputGate()
    private var observers = Set<AnyCancellable>()
    private var returnTask:Task<Void,Never>?
    private var memory:InputMemory?
    /// The system itself has closed the port. Then only a person opens it again.
    private var refused = false
    @Published var keeps = false {
        didSet { if keeps != oldValue { memory?.keeps = keeps } }
    }
    var recheck:()->Void = {}
    var onChange:(InputGate)->Void = { _ in }

    /// Only there can somebody take the permission away, and only while the app is in front. Many people leave it open
    /// behind everything else for days, and all that time their keys would stay with macOS.
    private static var settingsInFront:Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier:settingsIdentifier).contains { !$0.isTerminated && $0.isActive }
    }

    func start(_ defaults:UserDefaults = .standard) {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        let center = NotificationCenter.default
        // Deactivate before our guide opens Settings and whenever Settings is
        // launched or comes to the front. A click on it brings it there before
        // it can change anything.
        center.publisher(for:Self.willOpenSettings).sink { [weak self] _ in
            self?.pauseForSettings()
        }.store(in:&observers)
        let leaving = [NSWorkspace.didDeactivateApplicationNotification,NSWorkspace.didHideApplicationNotification,
                       NSWorkspace.didTerminateApplicationNotification]
        for name in [NSWorkspace.willLaunchApplicationNotification,NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification]+leaving {
            workspace.publisher(for:name).sink { [weak self] note in
                guard let self,let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.bundleIdentifier == Self.settingsIdentifier else { return }
                if leaving.contains(name) { self.resumeLater() }
                else { self.pauseForSettings() }
            }.store(in:&observers)
        }
        send(.settings(Self.settingsInFront))
        send(.trusted(AXIsProcessTrusted()))
        let memory = InputMemory(defaults:defaults)
        self.memory = memory
        keeps = memory.begin()
        resume()
    }
    /// Nobody is in System Settings and the permission is there, so a new port is as safe as one that somebody opens by hand.
    func resume() {
        guard keeps,!refused,!gate.requested else { return }
        send(.request(true))
    }
    private func pauseForSettings() {
        send(.settings(true))
        resumeLater()
    }
    private func resumeLater() {
        returnTask?.cancel()
        returnTask = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(875)) } catch { return }
            guard let self,!Self.settingsInFront else { return }
            self.check()
        }
    }
    func check() {
        let inFront = Self.settingsInFront
        if inFront { send(.settings(true)) }
        send(.trusted(AXIsProcessTrusted()))
        recheck()
        if !inFront { send(.settings(false));resume() }
    }
    func setEnabled(_ value:Bool) {
        if value { refused = false;check() } else { keeps = false }
        send(.request(value))
    }
    func send(_ event:InputGate.Signal) {
        if case .disabled = event { refused = true }
        var next = gate
        next.receive(event)
        guard next != gate else { return }
        if next.open != gate.open { memory?.note(next.open) }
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
