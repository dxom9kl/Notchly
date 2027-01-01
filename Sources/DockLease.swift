import Foundation

/// Preserve complete property lists, including bookmark data and unknown
/// keys. The Dock may reorder dictionary keys when it serializes them.
struct DockList:Codable,Equatable {
    private let data:Data
    init(_ items:[[String:Any]]) throws {
        data = try PropertyListSerialization.data(fromPropertyList:items,format:.binary,options:0)
    }
    func items() throws -> [[String:Any]] {
        guard let value = try PropertyListSerialization.propertyList(from:data,format:nil) as? [[String:Any]] else {
            throw DockLease.Failure.unknownValue
        }
        return value
    }
    static func == (lhs:Self,rhs:Self) -> Bool {
        if lhs.data == rhs.data { return true }
        guard let a = try? lhs.items(),let b = try? rhs.items() else { return false }
        return (a as NSArray).isEqual(to:b)
    }
}

struct DockPins:Codable,Equatable {
    var apps:DockList?
    var others:DockList?

    /// macOS can clear either persistent list when it loads static-only
    /// tiles. Repair only empty lists, never an intervening nonempty edit.
    func recovering(from saved:Self) throws -> Self {
        var result = self
        if try apps?.items().isEmpty != false { result.apps = saved.apps }
        if try others?.items().isEmpty != false { result.others = saved.others }
        return result
    }

    func backup(in folder:URL) throws {
        var raw = [String:Any]()
        raw["persistent-apps"] = try apps?.items()
        raw["persistent-others"] = try others?.items()
        let file = folder.appendingPathComponent("Backups",isDirectory:true).appendingPathComponent("Native-Dock-pins.plist")
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true,
                                                attributes:[.posixPermissions:0o700])
        let data = try PropertyListSerialization.data(fromPropertyList:raw,format:.binary,options:0)
        try DockLease.save(data,to:file)
        guard try Data(contentsOf:file) == data else { throw DockLease.Failure.save }
    }
}

/// A missing preference must be restored by removal, not set to false.
struct DockAutohide: Codable, Equatable {
    var hidden:Bool?
    var delay:Double?
    /// A sustained push against the edge in a full-screen Space has its own timer.
    var pushDelay:Double?
    /// Attention requests can lift a tile out of the hidden Dock.
    var noBouncing:Bool?
    /// Mission Control shows the Dock of macOS although it is hidden, right on top of the one of Notchly.
    /// It can't be kept away from there, but with icons of a single point nobody sees it.
    var size:Double?
    var magnified:Bool?
    var intoApp:Bool?
    var runningOnly:Bool?
    var recents:Bool?
    var pins:DockPins?
    var fixed:DockPins?
    static let suppressionDelay = 3600.0
    static let suppressed = DockAutohide(hidden:true,delay:suppressionDelay,size:1,magnified:false)
    /// The smallest size that the settings of macOS offer. The Dock itself may correct a smaller one.
    static let smallest = 16.0

    /// Keep the Dock off screen but give its application tiles a real pitch.
    /// macOS uses that row as the destination for both ⌘M and the yellow button.
    func hiding(alignedSize:Double?,overlay:DockPins? = nil) -> Self {
        var result = Self.suppressed
        result.pushDelay = pushDelay
        result.noBouncing = noBouncing
        result.intoApp = intoApp
        result.runningOnly = runningOnly
        result.recents = recents
        result.pins = pins
        result.fixed = overlay ?? fixed
        if let alignedSize {
            result.size = alignedSize
            result.intoApp = true
            result.runningOnly = true
            result.recents = false
        }
        return result
    }

    struct Change:Equatable {
        var hidden = false
        var delay = false
        var pushDelay = false
        var noBouncing = false
        var size = false
        var magnified = false
        var intoApp = false
        var runningOnly = false
        var recents = false
        var apps = false
        var others = false
        var fixedApps = false
        var fixedOthers = false
        var hasChanges:Bool {
            hidden || delay || pushDelay || noBouncing || size || magnified || intoApp || runningOnly || recents ||
            apps || others || fixedApps || fixedOthers
        }
        init(_ from:DockAutohide,_ to:DockAutohide) {
            hidden = from.hidden != to.hidden
            delay = from.delay != to.delay
            pushDelay = from.pushDelay != to.pushDelay
            noBouncing = from.noBouncing != to.noBouncing
            size = from.size != to.size
            magnified = from.magnified != to.magnified
            intoApp = from.intoApp != to.intoApp
            runningOnly = from.runningOnly != to.runningOnly
            recents = from.recents != to.recents
            apps = from.pins?.apps != to.pins?.apps
            others = from.pins?.others != to.pins?.others
            fixedApps = from.fixed?.apps != to.fixed?.apps
            fixedOthers = from.fixed?.others != to.fixed?.others
        }
    }

    /// Whether nobody else has decided about the Dock in the meantime.
    var isOurs:Bool { hidden == Self.suppressed.hidden && delay == Self.suppressed.delay }
    /// A user changing attention effects is not moving the native icon row.
    var layout:Self {
        var result = self
        result.noBouncing = nil
        result.pins = nil
        result.fixed = nil
        return result
    }

    func restoring(_ original:Self,alignedSize:Double? = nil) -> Self {
        var result = restoringLook(original,alignedSize:alignedSize)
        if hidden == Self.suppressed.hidden { result.hidden = original.hidden }
        if delay == Self.suppressed.delay { result.delay = original.delay }
        return result
    }
    /// Restore just the values we still own, even after a change of hide delay.
    func restoringLook(_ original:Self,alignedSize:Double? = nil) -> Self {
        var result = self
        if let alignedSize {
            if size == alignedSize { result.size = original.size }
            if magnified == false { result.magnified = original.magnified }
            if intoApp == true { result.intoApp = original.intoApp }
            if runningOnly == true { result.runningOnly = original.runningOnly }
            if recents == false { result.recents = original.recents }
            return result
        }
        guard let size,size <= Self.smallest else { return result }
        result.size = original.size
        if magnified == Self.suppressed.magnified { result.magnified = original.magnified }
        return result
    }
}

struct DockLease {
    struct Ticket: Codable {
        var session:UUID
        var owner:Int32
        var saved:DockAutohide
        // Optional for recovery of receipts written by earlier versions.
        var alignedSize:Double?
        var overlay:DockPins?
        // Older receipts never owned the full-screen timer, even if the current
        // value happens to match our suppression delay.
        var appliedPushDelay:Double?
        // Missing on older receipts, and when the user already disabled bouncing.
        var appliedNoBouncing:Bool?
        var target:DockAutohide {
            var result = saved.hiding(alignedSize:alignedSize,overlay:overlay)
            if let appliedPushDelay { result.pushDelay = appliedPushDelay }
            if let appliedNoBouncing { result.noBouncing = appliedNoBouncing }
            return result
        }

        func restoringOverrides(_ current:DockAutohide) throws -> DockAutohide {
            var result = current
            if let appliedPushDelay,current.pushDelay == appliedPushDelay { result.pushDelay = saved.pushDelay }
            if let appliedNoBouncing,current.noBouncing == appliedNoBouncing { result.noBouncing = saved.noBouncing }
            guard let overlay,let pins = saved.pins else { return result }
            var fixed = current.fixed ?? DockPins()
            if fixed.apps == overlay.apps { fixed.apps = saved.fixed?.apps }
            if fixed.others == overlay.others { fixed.others = saved.fixed?.others }
            result.fixed = fixed == DockPins() ? nil:fixed
            result.pins = try (current.pins ?? DockPins()).recovering(from:pins)
            return result
        }
    }
    enum Failure:Error { case unknownValue,save,reload,active }
    let url:URL
    let read:() throws -> DockAutohide
    let write:(DockAutohide,DockAutohide.Change) throws -> Void
    let reload:()->Bool

    static func save(_ data:Data,to url:URL) throws {
        try data.write(to:url,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
    }

    func ticket() throws -> Ticket? {
        guard FileManager.default.fileExists(atPath:url.path) else { return nil }
        return try PropertyListDecoder().decode(Ticket.self,from:Data(contentsOf:url))
    }
    /// Persist the rollback before changing any key.
    func begin(owner:Int32,alignedSize:Double? = nil,overlay:DockPins? = nil,
               suppressPush:Bool = false,suppressBouncing:Bool = false) throws -> Ticket {
        if let alignedSize, !(16...128).contains(alignedSize) { throw Failure.unknownValue }
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        guard try ticket() == nil else { throw Failure.active }
        let saved = try read()
        if let overlay {
            guard alignedSize != nil,overlay.apps != nil,overlay.others != nil,
                  saved.fixed == nil,saved.runningOnly != true,let pins = saved.pins else { throw Failure.active }
            try pins.backup(in:folder)
        }
        let delay = DockAutohide.suppressionDelay
        let hold = suppressPush && (saved.pushDelay ?? 0) < delay
        let receipt = Ticket(session:UUID(),owner:owner,saved:saved,alignedSize:alignedSize,overlay:overlay,
                             appliedPushDelay:hold ? delay:nil,
                             appliedNoBouncing:suppressBouncing && saved.noBouncing != true ? true:nil)
        let data = try PropertyListEncoder().encode(receipt)
        try Self.save(data,to:url)
        return receipt
    }
    func apply(_ ticket:Ticket) throws {
        guard try self.ticket()?.session == ticket.session,try read() == ticket.saved else { throw Failure.active }
        let changes = DockAutohide.Change(ticket.saved,ticket.target)
        guard changes.hasChanges else { return }
        try write(ticket.target,changes)
        guard try read() == ticket.target else { throw Failure.save }
        guard reload() else { throw Failure.reload }
    }
    /// No reload here: reloading the Dock would make it clear the lists again.
    func repair(_ id:UUID) throws {
        guard let receipt = try ticket(),receipt.session == id,
              let overlay = receipt.overlay,let pins = receipt.saved.pins else { return }
        let current = try read()
        guard current.fixed == overlay,current.runningOnly == true else { throw Failure.active }
        var result = current
        result.pins = try (current.pins ?? DockPins()).recovering(from:pins)
        let changes = DockAutohide.Change(current,result)
        guard changes.hasChanges,try ticket()?.session == id else { return }
        try write(result,changes)
        guard try read().pins == result.pins else { throw Failure.save }
    }
    /// A reboot can outlive both the app and its pipe watcher. If the delay
    /// has since changed, ownership of the pair is lost. In particular another
    /// Dock may now rely on the same enabled autohide flag.
    enum Recovery:Equatable { case missing,restored,superseded }
    func recoverAfterExit(_ id:UUID) throws -> Recovery {
        guard try ticket()?.session == id else { return .missing }
        let current = try read()
        if current.delay != DockAutohide.suppressed.delay {
            guard let receipt = try ticket(),receipt.session == id else { return .missing }
            let result = try receipt.restoringOverrides(current.restoringLook(receipt.saved,alignedSize:receipt.alignedSize))
            let edits = DockAutohide.Change(current,result)
            if edits.hasChanges {
                try write(result,edits)
                guard try read() == result else { throw Failure.save }
                if !reload() { throw Failure.reload }
            }
            try FileManager.default.removeItem(at:url)
            return .superseded
        }
        return try restore(id) ? .restored:.missing
    }

    @discardableResult
    func restore(_ id:UUID,restart:Bool = true) throws -> Bool {
        guard let receipt = try ticket(), receipt.session == id else { return false }
        let current = try read()
        let result = try receipt.restoringOverrides(current.restoring(receipt.saved,alignedSize:receipt.alignedSize))
        let edits = DockAutohide.Change(current,result)
        if edits.hasChanges {
            try write(result,edits)
            guard try read() == result else { throw Failure.save }
            if restart && !reload() { throw Failure.reload }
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
