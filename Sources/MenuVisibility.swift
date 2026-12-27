import AppKit
import ObjectiveC

/// macOS 27 arranges a whole app's status items as one unit. New apps stay visible.
/// Only an explicit choice from the real menu-bar inventory ever enters this set.
struct MenuVisibilitySelection {
    enum ShowWhen: String, CaseIterable {
        case never, foreground, battery, display, call
        var title: String {
            switch self {
            case .never: tr("Без правила","No rule","Без правила")
            case .foreground: tr("Програма активна","App is active","Окно активно")
            case .battery: tr("Від батареї","On battery","От батареи")
            case .display: tr("Інший дисплей","External display","Внешний экран")
            case .call: tr("Під час дзвінка","During calls","Во время звонка")
            }
        }
    }
    private static let ruleKey = "panel.menuBar.visibleWhen"
    private(set) var rules: [String:ShowWhen] = [:]
    private static let preference = "panel.menuBar.hiddenOwners"
    private static let previousPreference = "panel.menuBar.previousOwners"
    private let defaults: UserDefaults?
    private(set) var hidden: Set<String>
    private(set) var previous: Set<String>?

    init(_ defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        let saved = defaults?.dictionary(forKey:Self.ruleKey) as? [String:String] ?? [:]
        rules = saved.filter { Self.isUserApp($0.key) }.compactMapValues(ShowWhen.init(rawValue:))
        hidden = Set((defaults?.stringArray(forKey: Self.preference) ?? []).filter(Self.isUserApp))
        previous = defaults?.stringArray(forKey: Self.previousPreference).map { Set($0.filter(Self.isUserApp)) }
    }

    mutating func setRule(_ rule:ShowWhen, for key:String) {
        guard Self.isUserApp(key), hidden.contains(key) else { return }
        rules[key] = rule == .never ? nil:rule
        defaults?.set(rules.mapValues(\.rawValue),forKey:Self.ruleKey)
    }

    /// The stored choice never changes when the active application or a device changes.
    func exceptions(active:String?, onBattery:Bool, external:Bool, call:Bool) -> Set<String> {
        Set(rules.compactMap { owner, rule -> String? in
            guard hidden.contains(owner) else { return nil }
            switch rule {
            case .never: return nil
            case .foreground: return active == owner ? owner:nil
            case .battery: return onBattery ? owner:nil
            case .display: return external ? owner:nil
            case .call: return call ? owner:nil
            }
        })
    }

    // Neither build may hide the other's stop control, even during the
    // first inventory scan or while a previous selection is being migrated.
    private static let protected:Set<String> = ["ua.obriy.notch","ua.obriy.notch.preview2"]
    static func isUserApp(_ owner: String) -> Bool {
        !owner.isEmpty && !protected.contains(owner) && !owner.hasPrefix("com.apple.")
    }

    mutating func mark(_ ids: Set<String>, hidden conceal: Bool) {
        let old = hidden
        if conceal { hidden.formUnion(ids.filter(Self.isUserApp)) }
        else { hidden.subtract(ids) }
        guard hidden != old else { return }
        persist()
    }

    private func persist() {
        if hidden.isEmpty { defaults?.removeObject(forKey: Self.preference) }
        else { defaults?.set(hidden.sorted(), forKey: Self.preference) }
    }

    /// Remember the exact choices before a bulk edit, including absent apps.
    mutating func checkpoint() {
        previous = hidden
        defaults?.set(hidden.sorted(), forKey: Self.previousPreference)
    }

    mutating func undo() {
        guard let previous else { return }
        hidden = previous
        self.previous = nil
        defaults?.removeObject(forKey: Self.previousPreference)
        persist()
    }

    mutating func reset() {
        guard !hidden.isEmpty else { return }
        checkpoint()
        mark(hidden, hidden: false)
    }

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
            persist()
        }
    }

    struct Policy: Equatable {
        let excluded: Set<String>
        let allowed: [String]
    }

    func policy(running: Set<String>, inventory: Set<String>, aliases: [String: Set<String>] = [:],
                revealing: String? = nil, exceptions: Set<String> = []) -> Policy? {
        var owners = hidden.intersection(inventory).subtracting(exceptions)
        if let revealing { owners.remove(revealing) }
        var excluded = owners
        for owner in owners {
            if let ids = aliases[owner] { excluded.formUnion(ids.filter(Self.isUserApp)) }
        }
        excluded.formIntersection(running)
        guard !excluded.isEmpty else { return nil }
        return Policy(excluded: excluded, allowed: running.subtracting(excluded).union(Self.protected).sorted())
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

protocol MenuVisibilityDriver {
    func configuration(for identifiers: [String]) -> NSObject?
    func makeToken() -> NSObject?
    func start(_ token: NSObject, configuration: NSObject, reply: @escaping MenuVisibilityAPI.Reply)
    func end(_ token: NSObject)
}

extension MenuVisibilityAPI.Interface: MenuVisibilityDriver {}

@MainActor
final class MenuVisibility {
    enum State: Equatable {
        case idle, applying, active, unavailable, needsInstall, refused, paused
        case camera, microphone, missingIndicator
    }
    private let api: MenuVisibilityDriver?
    private var current: NSObject?
    private var pending: NSObject?
    private var request: MenuVisibilitySelection.Policy?
    private var watchdog: Task<Void, Never>?
    private var generation = 0
    private(set) var state = State.idle {
        didSet { if oldValue != state { onChange(state) } }
    }
    var onChange: (State) -> Void = { _ in }

    init(api: MenuVisibilityDriver? = MenuVisibilityAPI.current) { self.api = api }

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
        request = policy
        // Do not invalidate a token in the middle of activation for every
        // click. A burst of choices only needs the last configuration.
        if pending == nil { activate(policy) }
    }

    private func activate(_ policy: MenuVisibilitySelection.Policy) {
        guard let api, let config = api.configuration(for: policy.allowed), let token = api.makeToken() else {
            restore(.unavailable)
            return
        }
        generation &+= 1
        let attempt = generation
        watchdog?.cancel()
        pending = token
        state = .applying
        watchdog = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            self?.finish(policy, attempt: attempt, success: false)
        }
        api.start(token, configuration: config) { [weak self] error in
            let success = error == nil
            DispatchQueue.main.async {
                self?.finish(policy, attempt: attempt, success: success)
            }
        }
    }

    private func finish(_ policy: MenuVisibilitySelection.Policy, attempt: Int, success: Bool) {
        guard generation == attempt, let api, let token = pending, let request else { return }
        watchdog?.cancel()
        watchdog = nil
        pending = nil
        if success {
            if let old = current { api.end(old) }
            current = token
        } else { api.end(token) }
        if request != policy { activate(request) }
        else if success { state = .active }
        else { restore(.refused) }
    }
}
