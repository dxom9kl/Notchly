import AppKit
import Foundation

/// A companion process of the signed app holds the rollback receipt open
/// for the lifetime of a session, including the optional temporary tile row.
@MainActor
final class SystemDock {
    static let flag = "--notchly-dock-restore"
    private static let domain = "com.apple.dock" as CFString
    private static let key = "dock.system"
    private static let pushKey = "digduration-duration"
    private static let bounceKey = "no-bouncing"
    static var orientation:DockEdge {
        let raw = CFPreferencesCopyAppValue("orientation" as CFString,domain) as? String
        return DockEdge(rawValue:raw ?? "") ?? .bottom
    }
    private static func operation(lists:Bool = false) -> DockLease {
        let id = Bundle.main.bundleIdentifier ?? "Notchly"
        let support = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        let url = support.appendingPathComponent(id,isDirectory:true).appendingPathComponent("DockRecovery.plist")
        return DockLease(url:url,read:{ try read(lists:lists) },write:write,reload:reload)
    }
    private static func sync() -> Bool {
        CFPreferencesSynchronize(domain,kCFPreferencesCurrentUser,kCFPreferencesAnyHost)
    }
    // On macOS 27 a full-screen Space can reveal the Dock independently of
    // autohide-delay. Never claim a managed, host-specific or unfamiliar value.
    private static func edgePush() -> (supported:Bool,delay:Double?) {
        let key = pushKey as CFString
        guard #available(macOS 27.0, *),!CFPreferencesAppValueIsForced(key,domain),
              CFPreferencesCopyValue(key,domain,kCFPreferencesCurrentUser,kCFPreferencesCurrentHost) == nil
        else { return (false,nil) }
        guard let raw = CFPreferencesCopyValue(key,domain,kCFPreferencesCurrentUser,kCFPreferencesAnyHost)
        else { return (true,nil) }
        guard CFGetTypeID(raw) == CFNumberGetTypeID(),let number = raw as? NSNumber,
              number.doubleValue.isFinite,number.doubleValue >= 0 else { return (false,nil) }
        return (true,number.doubleValue)
    }
    // Autohide delays edge reveals, but doesn't prevent attention requests
    // from bouncing a native icon through the replacement bar.
    private static func bounceSetting() -> (supported:Bool,disabled:Bool?) {
        let key = bounceKey as CFString
        guard !CFPreferencesAppValueIsForced(key,domain),
              CFPreferencesCopyValue(key,domain,kCFPreferencesCurrentUser,kCFPreferencesCurrentHost) == nil
        else { return (false,nil) }
        guard let raw = CFPreferencesCopyValue(key,domain,kCFPreferencesCurrentUser,kCFPreferencesAnyHost)
        else { return (true,nil) }
        guard CFGetTypeID(raw) == CFBooleanGetTypeID(),let disabled = raw as? Bool else { return (false,nil) }
        return (true,disabled)
    }
    private static func read(lists:Bool = false) throws -> DockAutohide {
        guard sync() else { throw DockLease.Failure.save }
        func value(_ key:String) throws -> NSNumber? {
            guard let v = CFPreferencesCopyValue(key as CFString,domain,kCFPreferencesCurrentUser,kCFPreferencesAnyHost) else { return nil }
            guard let number = v as? NSNumber,number.doubleValue.isFinite else { throw DockLease.Failure.unknownValue }
            return number
        }
        func flag(_ key:String) throws -> Bool? {
            guard let v = try value(key) else { return nil }
            guard v == 0 || v == 1 else { throw DockLease.Failure.unknownValue }
            return v.boolValue
        }
        var state = DockAutohide(hidden:try flag("autohide"),delay:try value("autohide-delay")?.doubleValue,
                            pushDelay:edgePush().delay,noBouncing:bounceSetting().disabled,
                            size:try value("tilesize")?.doubleValue,magnified:try flag("magnification"),
                            intoApp:try flag("minimize-to-application"),runningOnly:try flag("static-only"),
                            recents:try flag("show-recents"))
        if lists {
            func list(_ key:String) throws -> DockList? {
                guard let raw = CFPreferencesCopyValue(key as CFString,domain,kCFPreferencesCurrentUser,kCFPreferencesAnyHost) else { return nil }
                guard let rows = raw as? [[String:Any]] else { throw DockLease.Failure.unknownValue }
                return try DockList(rows)
            }
            state.pins = try DockPins(apps:list("persistent-apps"),others:list("persistent-others"))
            let fixed = try DockPins(apps:list("static-apps"),others:list("static-others"))
            if fixed != DockPins() { state.fixed = fixed }
        }
        return state
    }

    /// Do not take ownership of a managed row or of host-specific overrides.
    private static func available() -> Bool {
        let keys = ["static-only","static-apps","static-others","persistent-apps","persistent-others",
                    "tilesize","magnification","minimize-to-application","show-recents"]
        return keys.allSatisfy {
            !CFPreferencesAppValueIsForced($0 as CFString,domain) &&
            CFPreferencesCopyValue($0 as CFString,domain,kCFPreferencesCurrentUser,kCFPreferencesCurrentHost) == nil
        }
    }

    private static func write(_ value:DockAutohide,changes:DockAutohide.Change) throws {
        var edits = [String:Any](),remove = [String]()
        func set(_ key:String,_ new:Any?) {
            if let new { edits[key] = new }
            else { remove.append(key) }
        }
        if changes.hidden { set("autohide",value.hidden) }
        if changes.delay { set("autohide-delay",value.delay) }
        if changes.pushDelay {
            guard edgePush().supported else { throw DockLease.Failure.active }
            set(pushKey,value.pushDelay)
        }
        if changes.noBouncing {
            guard bounceSetting().supported else { throw DockLease.Failure.active }
            set(bounceKey,value.noBouncing)
        }
        if changes.size { set("tilesize",value.size) }
        if changes.magnified { set("magnification",value.magnified) }
        if changes.intoApp { set("minimize-to-application",value.intoApp) }
        if changes.runningOnly { set("static-only",value.runningOnly) }
        if changes.recents { set("show-recents",value.recents) }
        if changes.fixedApps { set("static-apps",try value.fixed?.apps?.items()) }
        if changes.fixedOthers { set("static-others",try value.fixed?.others?.items()) }
        if changes.apps { set("persistent-apps",try value.pins?.apps?.items()) }
        if changes.others { set("persistent-others",try value.pins?.others?.items()) }
        CFPreferencesSetMultiple(edits as CFDictionary,remove as CFArray,domain,kCFPreferencesCurrentUser,kCFPreferencesAnyHost)
        guard sync() else { throw DockLease.Failure.save }
    }
    private static func reload() -> Bool {
        // Only the system Dock is asked for a normal restart. Never touch an
        // application with a similar display name, or forcibly end a process.
        let rows = NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock")
        guard let app = rows.first(where:{
            $0.bundleURL?.standardizedFileURL.path == "/System/Library/CoreServices/Dock.app"
        }) else { return rows.isEmpty }
        return app.isTerminated || app.terminate()
    }
    static func restoreOnly() {
        guard CommandLine.arguments.count == 3,
              let id = UUID(uuidString:CommandLine.arguments[2]),
              let ticket = try? operation().ticket(),ticket.session == id,
              getppid() == ticket.owner || getppid() == 1 else { return }
        DockLease.afterParent(.standardInput) { _ = try? operation(lists:ticket.overlay != nil).restore(id) }
    }

    private var session:DockLease.Ticket?
    private var helper:Process?
    private var channel:FileHandle?
    private var started = false
    private var applying = false
    private weak var owner:DockStore?
    private var resize:Task<Void,Never>?
    private var repair:Task<Void,Never>?
    private var requested:NativeDockLayout.Plan?
    private(set) var applied:NativeDockLayout.Plan?

    /// Dock can reset persistent lists asynchronously when it first loads
    /// static-only tiles. Check after startup, never on animation frames.
    func dockDidLaunch() {
        guard let session,session.overlay != nil else { return }
        repair?.cancel()
        let id = session.session
        repair = Task { [weak self] in
            for pause in [800,1600,2400,3200,5000] {
                do { try await Task.sleep(for:.milliseconds(pause)) } catch { return }
                guard let self,self.session?.session == id else { return }
                do { try Self.operation(lists:true).repair(id) }
                catch { fail();return }
            }
        }
    }

    func refresh(_ store:DockStore,hasPanel:Bool,plan:NativeDockLayout.Plan? = nil,onResize:@escaping () -> Void = {}) {
        guard !applying else { return }
        applying = true
        defer { applying = false }
        self.owner = store
        do {
            if !started {
                if let old = try Self.operation().ticket() {
                    if kill(old.owner,0) == 0 && old.owner != getpid() { throw DockLease.Failure.active }
                    _ = try Self.operation(lists:old.overlay != nil).recoverAfterExit(old.session)
                    started = true
                    // A stale receipt means neither the app nor its helper
                    // finished a normal exit. Never take over again on startup.
                    if store.options.flag(Self.key) {
                        store.options.setFlag(Self.key,false)
                        store.flush()
                        store.notify(tr("Після перерваного сеансу керування Dock вимкнено.",
                                        "Dock replacement was turned off after an interrupted session.",
                                        "После прерванного сеанса замена Dock отключена."))
                    }
                    return
                }
                started = true
            }
            guard hasPanel && store.options.enabled && store.options.flag(Self.key) else {
                try stop()
                return
            }
            if let session {
                let current = try Self.read()
                let changedPush = session.appliedPushDelay != nil && current.pushDelay != session.appliedPushDelay
                if !current.isOurs || changedPush || (session.alignedSize != nil && current.layout != session.target.layout) {
                    try stop()
                    store.options.setFlag(Self.key,false)
                    store.notify(tr("Збережено зовнішні зміни Dock.","Kept your changes to the macOS Dock.","Изменения системного Dock сохранены."))
                    return
                }
                // Coalesce slider changes, launches and workspace switches.
                // New applications already appended by macOS require no restart.
                if requested != plan {
                    resize?.cancel()
                    resize = nil
                    requested = plan
                    if let applied,let plan,!applied.accommodates(plan) {
                        resize = Task { [weak self] in
                            do { try await Task.sleep(for:.milliseconds(1500)) } catch { return }
                            self?.resize = nil
                            onResize()
                        }
                    }
                }
                if let applied,let plan,applied.accommodates(plan) { return }
                guard applied != plan,resize == nil else { return }
                // Hand back the receipt before acquiring the next one. The new
                // settings are applied with a single restart, never two.
                try stop(restart:false)
            }
            let op = Self.operation(lists:plan != nil)
            let existing = try Self.read()
            if existing.hidden == true,let delay = existing.delay,delay >= 60 {
                store.options.setFlag(Self.key,false)
                store.notify(tr("Інша програма вже приховала Dock. Його параметри збережено.",
                                "Dock already has a long hide delay. Its settings were preserved.",
                                "Для Dock уже задана долгая задержка. Его настройки сохранены."))
                return
            }
            if plan != nil,!Self.available() { throw DockLease.Failure.active }
            let receipt = try op.begin(owner:getpid(),alignedSize:plan?.size,overlay:plan?.overlay(),
                                       suppressPush:Self.edgePush().supported,suppressBouncing:Self.bounceSetting().supported)
            requested = plan
            applied = plan
            session = receipt
            guard let executable = Bundle.main.executableURL else { throw DockLease.Failure.save }
            let process = Process(),pipe = Pipe()
            process.executableURL = executable
            process.arguments = [Self.flag,receipt.session.uuidString]
            process.standardInput = pipe
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.qualityOfService = .background
            process.terminationHandler = { [weak self] _ in
                Task { @MainActor in
                    guard let self,self.session?.session == receipt.session else { return }
                    self.fail()
                }
            }
            try process.run()
            channel = pipe.fileHandleForWriting
            helper = process
            try op.apply(receipt)
            dockDidLaunch()
        } catch { fail() }
    }
    private func fail() {
        guard let owner else { return }
        try? stop()
        if owner.options.flag(Self.key) { owner.options.setFlag(Self.key,false) }
        owner.notify(tr("Не вдалося застосувати стан системного Dock. Перевір параметри macOS.",
                        "Could not apply the system Dock settings. Check macOS settings.",
                        "Не удалось применить настройки системного Dock. Проверь их в macOS."))
    }
    private func stop(restart:Bool = true) throws {
        resize?.cancel()
        resize = nil
        repair?.cancel()
        repair = nil
        requested = nil
        applied = nil
        guard let receipt = session else { return }
        defer {
            session = nil
            try? channel?.close()
            channel = nil
            helper = nil
        }
        try Self.operation(lists:receipt.overlay != nil).restore(receipt.session,restart:restart)
    }
    func exit() { try? stop() }
}
