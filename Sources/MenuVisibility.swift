import AppKit
import ObjectiveC

/// macOS 27 arranges a whole app's status items as one unit. New apps stay visible.
/// Only an explicit choice from the real menu-bar inventory ever enters this set.
struct MenuVisibilitySelection {
    private static let preference = "panel.menuBar.hiddenOwners"
    private let defaults: UserDefaults?
    private(set) var hidden: Set<String>

    init(_ defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        hidden = Set((defaults?.stringArray(forKey: Self.preference) ?? []).filter(Self.isUserApp))
    }

    static func isUserApp(_ owner: String) -> Bool {
        !owner.isEmpty && owner != "ua.obriy.notch" && !owner.hasPrefix("com.apple.")
    }

    mutating func mark(_ ids: Set<String>, hidden conceal: Bool) {
        if conceal { hidden.formUnion(ids.filter(Self.isUserApp)) }
        else { hidden.subtract(ids) }
        if hidden.isEmpty { defaults?.removeObject(forKey: Self.preference) }
        else { defaults?.set(hidden.sorted(), forKey: Self.preference) }
    }

    mutating func reset() { mark(hidden, hidden: false) }

    /// Earlier selections used the bundle that published a button. A helper
    /// now follows its enclosing app when one of them was already hidden.
    mutating func groupHelpers(_ aliases: [String: Set<String>]) {
        var merged = hidden
        for (owner, ids) in aliases where Self.isUserApp(owner) && !hidden.isDisjoint(with: ids) {
            merged.subtract(ids)
            merged.insert(owner)
        }
        if merged != hidden {
            hidden = merged
            defaults?.set(hidden.sorted(), forKey: Self.preference)
        }
    }

    struct Policy: Equatable {
        let excluded: Set<String>
        let allowed: [String]
    }

    func policy(running: Set<String>, inventory: Set<String>, aliases: [String: Set<String>] = [:],
                revealing: String? = nil) -> Policy? {
        var owners = hidden.intersection(inventory)
        if let revealing { owners.remove(revealing) }
        var excluded = owners
        for owner in owners {
            if let ids = aliases[owner] { excluded.formUnion(ids.filter(Self.isUserApp)) }
        }
        excluded.formIntersection(running)
        guard !excluded.isEmpty else { return nil }
        return Policy(excluded: excluded, allowed: running.subtracting(excluded).union(["ua.obriy.notch"]).sorted())
    }
}

/// Keep the optional system interface in one place. No system preferences are written.
/// Losing the assertion (including process exit) restores the original menu bar.
enum MenuVisibilityAPI {
    static var modern: Bool { ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 }
    typealias Reply = @convention(block) (NSError?) -> Void

    struct Interface {
        private let configuration: AnyClass
        private let assertion: AnyClass
        private let configure = NSSelectorFromString("initWithAllowedSystemItems:allowedBundleIdentifiers:")
        private let activate = NSSelectorFromString("activateWithConfiguration:completionHandler:")
        private let stop = NSSelectorFromString("invalidate")

        init?() {
            guard MenuVisibilityAPI.modern,
                  dlopen("/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore", RTLD_LOCAL | RTLD_LAZY) != nil,
                  let config = NSClassFromString("MBAssessmentModeConfiguration") as? NSObject.Type,
                  let token = NSClassFromString("MBAssessmentModeAssertion") as? NSObject.Type else { return nil }
            configuration = config
            assertion = token
            guard matches(config, configure, ["@", "@", ":", "@", "@"]),
                  matches(token, activate, ["v", "@", ":", "@", "@?"]),
                  matches(token, stop, ["v", "@", ":"]),
                  matches(token, NSSelectorFromString("init"), ["@", "@", ":"]) else { return nil }
        }

        private func matches(_ cls: AnyClass, _ selector: Selector, _ signature: [String]) -> Bool {
            guard let method = class_getInstanceMethod(cls, selector),
                  method_getNumberOfArguments(method) == signature.count - 1 else { return false }
            for index in signature.indices {
                guard let pointer = index == 0 ? method_copyReturnType(method) : method_copyArgumentType(method, UInt32(index - 1)) else { return false }
                defer { free(pointer) }
                if String(cString: pointer) != signature[index] { return false }
            }
            return true
        }

        private func allocate(_ cls: AnyClass) -> UnsafeMutableRawPointer? {
            typealias Alloc = @convention(c) (AnyClass, Selector) -> UnsafeMutableRawPointer?
            let selector = NSSelectorFromString("alloc")
            guard let method = class_getClassMethod(cls, selector) else { return nil }
            return unsafeBitCast(method_getImplementation(method), to: Alloc.self)(cls, selector)
        }

        func configuration(for identifiers: [String]) -> NSObject? {
            typealias Init = @convention(c) (UnsafeMutableRawPointer, Selector, NSArray, NSArray) -> Unmanaged<NSObject>?
            guard let method = class_getInstanceMethod(configuration, configure), let storage = allocate(configuration) else { return nil }
            let make = unsafeBitCast(method_getImplementation(method), to: Init.self)
            // All nine standard system items, including the clock and Control Center.
            let system = (0...8).map { NSNumber(value: $0) }
            return make(storage, configure, system as NSArray, identifiers as NSArray)?.takeRetainedValue()
        }

        func makeToken() -> NSObject? {
            typealias Init = @convention(c) (UnsafeMutableRawPointer, Selector) -> Unmanaged<NSObject>?
            let selector = NSSelectorFromString("init")
            guard let method = class_getInstanceMethod(assertion, selector), let storage = allocate(assertion) else { return nil }
            return unsafeBitCast(method_getImplementation(method), to: Init.self)(storage, selector)?.takeRetainedValue()
        }

        func start(_ token: NSObject, configuration: NSObject, reply: @escaping Reply) {
            typealias Launch = @convention(c) (NSObject, Selector, NSObject, Reply) -> Void
            guard let method = class_getInstanceMethod(assertion, activate) else {
                reply(NSError(domain: "Notchly.MenuVisibility", code: 1))
                return
            }
            let send = unsafeBitCast(method_getImplementation(method), to: Launch.self)
            send(token, activate, configuration, reply)
        }

        func end(_ token: NSObject) {
            typealias End = @convention(c) (NSObject, Selector) -> Void
            guard let method = class_getInstanceMethod(assertion, stop) else { return }
            unsafeBitCast(method_getImplementation(method), to: End.self)(token, stop)
        }
    }

    static let current = Interface()
}

@MainActor
final class MenuVisibility {
    enum State: Equatable { case idle, applying, active, unavailable, needsInstall, refused, paused }
    private let api = MenuVisibilityAPI.current
    private var current: NSObject?
    private var pending: NSObject?
    private var request: MenuVisibilitySelection.Policy?
    private var watchdog: Task<Void, Never>?
    private var generation = 0
    private(set) var state = State.idle {
        didSet { if oldValue != state { onChange(state) } }
    }
    var onChange: (State) -> Void = { _ in }

    func restore(_ reason: State = .idle) {
        generation &+= 1
        watchdog?.cancel()
        watchdog = nil
        if let pending { api?.end(pending) }
        if let current { api?.end(current) }
        pending = nil
        current = nil
        request = nil
        state = reason
    }

    func apply(_ policy: MenuVisibilitySelection.Policy?) {
        guard let policy else { restore(); return }
        guard request != policy else { return }
        guard let api, let config = api.configuration(for: policy.allowed), let token = api.makeToken() else {
            restore(.unavailable)
            return
        }
        generation &+= 1
        let attempt = generation
        watchdog?.cancel()
        if let pending { api.end(pending) }
        pending = token
        request = policy
        state = .applying
        watchdog = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            guard let self, generation == attempt, pending != nil else { return }
            restore(.refused)
        }
        api.start(token, configuration: config) { [weak self] error in
            let success = error == nil
            DispatchQueue.main.async {
                guard let self, self.generation == attempt, let accepted = self.pending else { return }
                guard success else { self.restore(.refused); return }
                self.watchdog?.cancel()
                self.watchdog = nil
                if let old = self.current { api.end(old) }
                self.current = accepted
                self.pending = nil
                self.state = .active
            }
        }
    }
}
