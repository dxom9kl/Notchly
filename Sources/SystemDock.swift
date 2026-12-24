import AppKit
import Foundation

/// Opt-in coexistence with the macOS Dock. No system applications or
/// persistent-apps entries are changed. A short-lived helper of this signed
/// binary owns the emergency cleanup for the session.
@MainActor
final class SystemDock {
    static let flag = "--notchly-dock-restore"
    private static let domain = "com.apple.dock" as CFString
    private static let key = "dock.system"
    private static var operation:DockLease {
        let id = Bundle.main.bundleIdentifier ?? "Notchly"
        let support = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        let url = support.appendingPathComponent(id,isDirectory:true).appendingPathComponent("DockRecovery.plist")
        return DockLease(url:url,read:read,write:write,reload:reload)
    }
    private static func sync() -> Bool {
        CFPreferencesSynchronize(domain,kCFPreferencesCurrentUser,kCFPreferencesAnyHost)
    }
    private static func read() throws -> DockAutohide {
        guard sync() else { throw DockLease.Failure.save }
        func value(_ key:String) throws -> NSNumber? {
            guard let v = CFPreferencesCopyValue(key as CFString,domain,kCFPreferencesCurrentUser,kCFPreferencesAnyHost) else { return nil }
            guard let number = v as? NSNumber,number.doubleValue.isFinite else { throw DockLease.Failure.unknownValue }
            return number
        }
        let hidden = try value("autohide")
        guard hidden == nil || hidden == 0 || hidden == 1 else { throw DockLease.Failure.unknownValue }
        return DockAutohide(hidden:hidden?.boolValue,delay:try value("autohide-delay")?.doubleValue,
                            size:try value("tilesize")?.doubleValue,magnified:try value("magnification")?.boolValue)
    }
    private static func write(_ value:DockAutohide,changes:DockAutohide.Change) throws {
        if changes.hidden {
            CFPreferencesSetValue("autohide" as CFString,value.hidden.map(NSNumber.init(value:)),
                                  domain,kCFPreferencesCurrentUser,kCFPreferencesAnyHost)
        }
        if changes.delay {
            CFPreferencesSetValue("autohide-delay" as CFString,value.delay.map(NSNumber.init(value:)),
                                  domain,kCFPreferencesCurrentUser,kCFPreferencesAnyHost)
        }
        if changes.size {
            CFPreferencesSetValue("tilesize" as CFString,value.size.map(NSNumber.init(value:)),
                                  domain,kCFPreferencesCurrentUser,kCFPreferencesAnyHost)
        }
        if changes.magnified {
            CFPreferencesSetValue("magnification" as CFString,value.magnified.map(NSNumber.init(value:)),
                                  domain,kCFPreferencesCurrentUser,kCFPreferencesAnyHost)
        }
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
              let ticket = try? operation.ticket(),ticket.session == id,
              getppid() == ticket.owner || getppid() == 1 else { return }
        DockLease.afterParent(.standardInput) { _ = try? operation.restore(id) }
    }

    private var session:DockLease.Ticket?
    private var helper:Process?
    private var channel:FileHandle?
    private var started = false
    private var applying = false
    private weak var owner:DockStore?

    func refresh(_ store:DockStore,hasPanel:Bool) {
        guard !applying else { return }
        applying = true
        defer { applying = false }
        self.owner = store
        do {
            if !started {
                if let old = try Self.operation.ticket() {
                    if kill(old.owner,0) == 0 && old.owner != getpid() { throw DockLease.Failure.active }
                    _ = try Self.operation.recoverAfterExit(old.session)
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
            if session != nil {
                if try !Self.read().isOurs {
                    try stop()
                    store.options.setFlag(Self.key,false)
                    store.notify(tr("Збережено зовнішні зміни Dock.","Kept your changes to the macOS Dock.","Изменения системного Dock сохранены."))
                }
                return
            }
            let op = Self.operation
            let existing = try Self.read()
            if existing.hidden == true,let delay = existing.delay,delay >= 60 {
                store.options.setFlag(Self.key,false)
                store.notify(tr("Інша програма вже приховала Dock. Його параметри збережено.",
                                "Dock already has a long hide delay. Its settings were preserved.",
                                "Для Dock уже задана долгая задержка. Его настройки сохранены."))
                return
            }
            let receipt = try op.begin(owner:getpid())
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
    private func stop() throws {
        guard let receipt = session else { return }
        defer {
            session = nil
            try? channel?.close()
            channel = nil
            helper = nil
        }
        try Self.operation.restore(receipt.session)
    }
    func exit() { try? stop() }
}
