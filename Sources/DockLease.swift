import Foundation

/// Only two keys may be written. The user's Dock contents do not pass
/// through this type, even temporarily. A missing preference is distinct
/// from an explicit false or zero and must be restored by removal.
struct DockAutohide: Codable, Equatable {
    var hidden:Bool?
    var delay:Double?
    static let suppressed = DockAutohide(hidden:true,delay:3600)

    struct Change:Equatable {
        var hidden = false
        var delay = false
        var hasChanges:Bool { hidden || delay }
        init(_ from:DockAutohide,_ to:DockAutohide) {
            hidden = from.hidden != to.hidden
            delay = from.delay != to.delay
        }
    }

    func restoring(_ original:Self) -> Self {
        Self(hidden:hidden == Self.suppressed.hidden ? original.hidden:hidden,
             delay:delay == Self.suppressed.delay ? original.delay:delay)
    }
}

struct DockLease {
    struct Ticket: Codable {
        var session:UUID
        var owner:Int32
        var saved:DockAutohide
    }
    enum Failure:Error { case unknownValue,save,reload,active }
    let url:URL
    let read:() throws -> DockAutohide
    let write:(DockAutohide,DockAutohide.Change) throws -> Void
    let reload:()->Bool

    func ticket() throws -> Ticket? {
        guard FileManager.default.fileExists(atPath:url.path) else { return nil }
        return try PropertyListDecoder().decode(Ticket.self,from:Data(contentsOf:url))
    }
    /// Persist the rollback before changing either key.
    func begin(owner:Int32) throws -> Ticket {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        guard try ticket() == nil else { throw Failure.active }
        let receipt = Ticket(session:UUID(),owner:owner,saved:try read())
        let data = try PropertyListEncoder().encode(receipt)
        try data.write(to:url,options:[.atomic])
        return receipt
    }
    func apply(_ ticket:Ticket) throws {
        guard try self.ticket()?.session == ticket.session,try read() == ticket.saved else { throw Failure.active }
        let changes = DockAutohide.Change(ticket.saved,.suppressed)
        guard changes.hasChanges else { return }
        try write(.suppressed,changes)
        guard try read() == .suppressed else { throw Failure.save }
        guard reload() else { throw Failure.reload }
    }
    /// A reboot can outlive both the app and its pipe watcher. If the delay
    /// has since changed, ownership of the pair is lost. In particular another
    /// Dock may now rely on the same enabled autohide flag.
    enum Recovery:Equatable { case missing,restored,superseded }
    func recoverAfterExit(_ id:UUID) throws -> Recovery {
        guard try ticket()?.session == id else { return .missing }
        let current = try read()
        if current.delay != DockAutohide.suppressed.delay {
            guard try ticket()?.session == id else { return .missing }
            try FileManager.default.removeItem(at:url)
            return .superseded
        }
        return try restore(id) ? .restored:.missing
    }

    @discardableResult
    func restore(_ id:UUID) throws -> Bool {
        guard let receipt = try ticket(), receipt.session == id else { return false }
        let current = try read()
        let result = current.restoring(receipt.saved)
        let edits = DockAutohide.Change(current,result)
        if edits.hasChanges {
            try write(result,edits)
            guard try read() == result else { throw Failure.save }
            if !reload() { throw Failure.reload }
        }
        if try ticket()?.session == id { try FileManager.default.removeItem(at:url) }
        return true
    }

    /// The child blocks on an anonymous pipe, without polling. Normal close
    /// restores synchronously first. On a crash the kernel closes the writer.
    static func afterParent(_ input:FileHandle,restore:()->Void) {
        _ = input.readDataToEndOfFile()
        restore()
    }
}
