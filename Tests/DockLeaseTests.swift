import Foundation

@main
struct DockLeaseTests {
    static func main() throws {
        let fm = FileManager.default
        let file = fm.temporaryDirectory.appendingPathComponent("NotchlyLease-"+UUID().uuidString)
        defer { try? fm.removeItem(at:file) }
        let ticket = file.appendingPathComponent("recovery.plist")
        let defaults = file.appendingPathComponent("test-domain.plist")
        let preferences = DockLease(url:ticket,read:{
            try PropertyListDecoder().decode(DockAutohide.self,from:Data(contentsOf:defaults))
        },write:{ setting,changes in
            var result = try PropertyListDecoder().decode(DockAutohide.self,from:Data(contentsOf:defaults))
            if changes.delay { result.delay = setting.delay }
            if changes.pushDelay { result.pushDelay = setting.pushDelay }
            if changes.noBouncing { result.noBouncing = setting.noBouncing }
            if changes.hidden { result.hidden = setting.hidden }
            if changes.size { result.size = setting.size }
            if changes.magnified { result.magnified = setting.magnified }
            if changes.intoApp { result.intoApp = setting.intoApp }
            if changes.runningOnly { result.runningOnly = setting.runningOnly }
            if changes.recents { result.recents = setting.recents }
            if changes.apps { result.pins?.apps = setting.pins?.apps }
            if changes.others { result.pins?.others = setting.pins?.others }
            if changes.fixedApps || changes.fixedOthers {
                var fixed = result.fixed ?? DockPins()
                if changes.fixedApps { fixed.apps = setting.fixed?.apps }
                if changes.fixedOthers { fixed.others = setting.fixed?.others }
                result.fixed = fixed == DockPins() ? nil:fixed
            }
            try PropertyListEncoder().encode(result).write(to:defaults,options:.atomic)
        },reload:{ true })
        try fm.createDirectory(at:file,withIntermediateDirectories:true)
        var checks = 0
        for hidden:Bool? in [nil,true,false] {
            for delay:Double? in [nil,0,0.125,5.0,3600] {
                for outside in 0...3 {
                    let look:(Double?,Bool?) = outside & 1 == 0 ? (50,true):(nil,nil)
                    let original = DockAutohide(hidden:hidden,delay:delay,size:look.0,magnified:look.1)
                    try PropertyListEncoder().encode(original).write(to:defaults,options:.atomic)
                    let lease = try preferences.begin(owner:123)
                    do { _ = try preferences.begin(owner:321);fatalError("concurrent lease") } catch DockLease.Failure.active {}
                    try preferences.apply(lease)
                    let applied = try preferences.read()
                    precondition(applied == .suppressed)
                    let skipped = try preferences.restore(UUID())
                    precondition(!skipped)
                    var changed = DockAutohide.suppressed
                    if outside & 1 != 0 { changed.hidden = false }
                    if outside & 2 != 0 { changed.delay = 0.73 }
                    // The Dock may correct a size that its settings don't offer.
                    if delay == 0.125 { changed.size = 16 }
                    try preferences.write(changed,.init(applied,changed))
                    let pipe = Pipe()
                    DispatchQueue.global().async { pipe.fileHandleForWriting.closeFile() }
                    DockLease.afterParent(pipe.fileHandleForReading) {
                        let ok = try? preferences.restore(lease.session)
                        precondition(ok == true)
                    }
                    let final = try preferences.read()
                    precondition(final.hidden == (outside & 1 == 0 ? hidden:false))
                    precondition(final.delay == (outside & 2 == 0 ? delay:0.73))
                    precondition(final.size == look.0 && final.magnified == look.1)
                    let removed = try preferences.ticket()
                    precondition(removed == nil)
                    checks += 1
                }
            }
        }
        // Both modes round-trip missing keys as well as explicit booleans.
        // A settings change uses a new receipt, with no intermediate Dock restart.
        for intoApp:Bool? in [nil,false,true] {
            for only:Bool? in [nil,false,true] {
                for recents:Bool? in [nil,false,true] {
                    let saved = DockAutohide(hidden:false,delay:0.2,size:55,magnified:true,
                                             intoApp:intoApp,runningOnly:only,recents:recents)
                    try PropertyListEncoder().encode(saved).write(to:defaults,options:.atomic)
                    let regular = try preferences.begin(owner:123)
                    try preferences.apply(regular)
                    let hidden = try preferences.read()
                    precondition(hidden.intoApp == intoApp && hidden.runningOnly == only && hidden.recents == recents)
                    try preferences.restore(regular.session,restart:false)
                    let native = try preferences.begin(owner:123,alignedSize:47)
                    try preferences.apply(native)
                    let now = try preferences.read()
                    precondition(now.isOurs && now.size == 47 && now.magnified == false)
                    precondition(now.intoApp == true && now.runningOnly == true && now.recents == false)
                    let stale = try preferences.restore(regular.session)
                    precondition(!stale)
                    let recovery = try preferences.recoverAfterExit(native.session)
                    let final = try preferences.read()
                    precondition(recovery == .restored && final == saved)
                    checks += 1
                }
            }
        }
        let prior = DockAutohide(hidden:nil,delay:nil,size:55,magnified:nil,intoApp:nil,runningOnly:nil,recents:nil)
        // Pushing through a full-screen edge is independent of hovering on
        // the desktop. Keep subsequent edits, including on crash recovery.
        for size:Double? in [nil,48] {
            for push:Double? in [nil,0,0.25,3600,7200] {
                for allowed in [false,true] {
                    for mode in 0...4 {
                        var source = prior
                        source.pushDelay = push
                        try PropertyListEncoder().encode(source).write(to:defaults,options:.atomic)
                        let session = try preferences.begin(owner:123,alignedSize:size,suppressPush:allowed)
                        try preferences.apply(session)
                        let active = try preferences.read()
                        let expected:Double? = allowed ? max(3600,push ?? 0):push
                        precondition(active.pushDelay == expected && active.delay == 3600)
                        let stored = try preferences.ticket()!
                        precondition(stored.saved == source && stored.target == active)
                        precondition((stored.appliedPushDelay != nil) == (push != expected))
                        var edit = active
                        if mode == 2 { edit.pushDelay = 0.125; source.pushDelay = 0.125 }
                        if mode == 3 { edit.pushDelay = nil; source.pushDelay = nil }
                        if mode == 4 { edit.delay = 5; source.delay = 5; source.hidden = true }
                        try preferences.write(edit,.init(active,edit))
                        if mode == 0 {
                            try preferences.restore(session.session,restart:false)
                        } else {
                            let result = try preferences.recoverAfterExit(session.session)
                            precondition(result == (mode == 4 ? .superseded:.restored))
                        }
                        let final = try preferences.read()
                        precondition(final == source)
                        checks += 1
                    }
                }
            }
        }
        // Suppression is scoped to the lease. Keep existing/managed values,
        // an absent key, and edits made while the native row was hidden.
        for size:Double? in [nil,48] {
            for original:Bool? in [nil,false,true] {
                for allowed in [false,true] {
                    for mode in 0...4 {
                        var source = prior
                        source.noBouncing = original
                        try PropertyListEncoder().encode(source).write(to:defaults,options:.atomic)
                        let lease = try preferences.begin(owner:123,alignedSize:size,suppressBouncing:allowed)
                        try preferences.apply(lease)
                        let active = try preferences.read()
                        let saved = try preferences.ticket()!
                        precondition(active.noBouncing == (allowed ? true:original))
                        precondition(saved.target == active && saved.saved == source)
                        precondition((saved.appliedNoBouncing != nil) == (allowed && original != true))
                        var edit = active
                        if mode == 2 { edit.noBouncing = false;source.noBouncing = false }
                        if mode == 3 { edit.noBouncing = nil;source.noBouncing = nil }
                        precondition(edit.layout == active.layout)
                        if mode == 4 { edit.delay = 9;source.delay = 9;source.hidden = true }
                        try preferences.write(edit,.init(active,edit))
                        if mode == 0 { try preferences.restore(lease.session) }
                        else { _ = try preferences.recoverAfterExit(lease.session) }
                        let final = try preferences.read()
                        precondition(final == source)
                        checks += 1
                    }
                }
            }
        }
        // An older receipt has no ownership record for the added settings.
        try PropertyListEncoder().encode(prior).write(to:defaults,options:.atomic)
        let legacy = try preferences.begin(owner:123)
        try preferences.apply(legacy)
        var externallyHeld = legacy.target
        externallyHeld.pushDelay = 3600
        externallyHeld.noBouncing = true
        try preferences.write(externallyHeld,.init(legacy.target,externallyHeld))
        try preferences.restore(legacy.session)
        let legacyResult = try preferences.read()
        precondition(legacyResult.pushDelay == 3600 && legacyResult.delay == nil && legacyResult.noBouncing == true)
        checks += 1
        for changedDelay in [false,true] {
            try PropertyListEncoder().encode(prior).write(to:defaults,options:.atomic)
            let native = try preferences.begin(owner:123,alignedSize:47)
            try preferences.apply(native)
            var external = native.target
            external.size = 48
            external.intoApp = false
            external.recents = true
            if changedDelay { external.delay = 73 }
            try preferences.write(external,.init(native.target,external))
            let recovery = try preferences.recoverAfterExit(native.session)
            let final = try preferences.read()
            precondition(recovery == (changedDelay ? .superseded:.restored))
            precondition(final.size == 48 && final.intoApp == false && final.recents == true)
            precondition(final.runningOnly == nil && final.magnified == nil)
            precondition(final.delay == (changedDelay ? 73:nil))
            checks += 1
        }
        for size:Double in [-1,1,15,129,.nan,.infinity] {
            do { _ = try preferences.begin(owner:123,alignedSize:size); fatalError("invalid native size") }
            catch DockLease.Failure.unknownValue {}
        }
        // The rollback receipt has to survive a partial write or a refused
        // Dock restart. The normal cleanup path must still respect later edits.
        for partialWrite in [true,false] {
            try PropertyListEncoder().encode(prior).write(to:defaults,options:.atomic)
            let faulty = DockLease(url:ticket,read:preferences.read,write:{ value,changes in
                var written = changes
                if partialWrite { written.size = false;written.recents = false }
                try preferences.write(value,written)
            },reload:{ false })
            let receipt = try faulty.begin(owner:123,alignedSize:47)
            do { try faulty.apply(receipt);fatalError("unexpected successful apply") }
            catch DockLease.Failure.save { precondition(partialWrite) }
            catch DockLease.Failure.reload { precondition(!partialWrite) }
            let before = try preferences.read()
            var edited = before
            edited.intoApp = false
            try preferences.write(edited,.init(before,edited))
            let restored = try preferences.restore(receipt.session)
            var expected = prior
            expected.intoApp = false
            let actual = try preferences.read()
            precondition(restored && actual == expected)
            checks += 1
        }
        // Simulate a hard restart. A second Dock took over the same
        // autohide flag but set its own delay before Notchly came back.
        for delay:Double? in [1000,0.73,nil,3600] {
            let saved = DockAutohide(hidden:false,delay:nil,size:64,magnified:nil)
            try PropertyListEncoder().encode(saved).write(to:defaults,options:.atomic)
            let owner = try preferences.begin(owner:123)
            try preferences.apply(owner)
            let outside = DockAutohide(hidden:true,delay:delay,size:1,magnified:false)
            try preferences.write(outside,.init(.suppressed,outside))
            let unrelated = try preferences.recoverAfterExit(UUID())
            precondition(unrelated == .missing)
            var restarts = 0,writes = 0
            let reboot = DockLease(url:ticket,read:preferences.read,write:{ setting,changes in
                writes += 1
                try preferences.write(setting,changes)
            },reload:{ restarts += 1;return true })
            let recovery = try reboot.recoverAfterExit(owner.session)
            let current = try reboot.read()
            if delay == 3600 {
                precondition(recovery == .restored && writes == 1 && restarts == 1 && current == saved)
            } else {
                // The other app keeps the Dock hidden its way, but nobody wants our tiny icons.
                let kept = DockAutohide(hidden:true,delay:delay,size:64,magnified:nil)
                precondition(recovery == .superseded && writes == 1 && restarts == 1 && current == kept)
            }
            let gone = try reboot.ticket()
            precondition(gone == nil)
            checks += 1
        }
        // Somebody who chooses a size while Notchly runs keeps it, and an old receipt without a size changes none.
        let mine = DockAutohide(hidden:true,delay:3600,size:42,magnified:true)
        precondition(mine.restoring(.init(hidden:false,delay:nil,size:64,magnified:false)) == .init(hidden:false,delay:nil,size:42,magnified:true))
        let old = try PropertyListDecoder().decode(DockAutohide.self,from:PropertyListEncoder().encode(["delay":0.5]))
        precondition(old.size == nil && DockAutohide(hidden:true,delay:3600,size:50,magnified:true).restoring(old) == .init(hidden:nil,delay:0.5,size:50,magnified:true))
        // A static-only restart on macOS 27 can empty either or both
        // persistent arrays after the original apply completed successfully.
        let raw:[[String:Any]] = (0..<13).map { i in
            ["GUID":100+i,"tile-data":["unknown-future-key":Data([0,UInt8(i),255]),"name":"App \(i)"] as [String:Any]]
        }
        let apps = try DockList(raw),others = try DockList([["tile-type":"directory-tile"]])
        let temporary = try DockPins(apps:DockList([["tile-type":"file-tile"]]),others:DockList([["tile-type":"small-spacer-tile"]]))
        let empty = try DockList([]),replacement = try DockList([["GUID":42]])
        let backup = file.appendingPathComponent("Backups/Native-Dock-pins.plist")
        for cleared in 0...3 {
            for earlyRepair in [true,false] {
                for exitMode in 0...2 {
                    var source = prior
                    source.pins = DockPins(apps:apps,others:others)
                    try PropertyListEncoder().encode(source).write(to:defaults,options:.atomic)
                    let lease = try preferences.begin(owner:123,alignedSize:48,overlay:temporary)
                    let saved = try PropertyListSerialization.propertyList(from:Data(contentsOf:backup),format:nil) as! [String:Any]
                    precondition((saved["persistent-apps"] as! NSArray).isEqual(to:raw))
                    for url in [ticket,backup] {
                        let mode = try fm.attributesOfItem(atPath:url.path)[.posixPermissions] as! NSNumber
                        precondition(mode.intValue == 0o600)
                    }
                    try preferences.apply(lease)
                    var clearedState = lease.target
                    if cleared & 1 != 0 { clearedState.pins?.apps = empty }
                    if cleared & 2 != 0 { clearedState.pins?.others = nil }
                    try preferences.write(clearedState,.init(lease.target,clearedState))
                    try preferences.repair(UUID())
                    let untouched = try preferences.read()
                    precondition(untouched == clearedState)
                    if earlyRepair {
                        let quiet = DockLease(url:ticket,read:preferences.read,write:preferences.write,
                                              reload:{ fatalError("repair must never restart the system Dock") })
                        try quiet.repair(lease.session)
                        let restored = try quiet.read()
                        precondition(restored == lease.target)
                    }
                    switch exitMode {
                    case 0: try preferences.restore(lease.session)
                    case 1: _ = try preferences.recoverAfterExit(lease.session)
                    default:
                        let before = try preferences.read()
                        var changed = before
                        changed.pins?.apps = replacement
                        changed.fixed?.others = replacement
                        changed.delay = 12
                        try preferences.write(changed,.init(before,changed))
                        let outcome = try preferences.recoverAfterExit(lease.session)
                        precondition(outcome == .superseded)
                        source.pins?.apps = replacement
                        source.fixed = DockPins(others:replacement)
                        source.delay = 12
                        source.hidden = true
                    }
                    let result = try preferences.read()
                    precondition(result == source && !fm.fileExists(atPath:ticket.path))
                    checks += 1
                }
            }
        }
        for existing in [DockPins(apps:empty),DockPins(others:others),temporary] {
            var occupied = prior
            occupied.fixed = existing
            occupied.pins = DockPins(apps:apps,others:empty)
            try PropertyListEncoder().encode(occupied).write(to:defaults,options:.atomic)
            do {
                _ = try preferences.begin(owner:123,alignedSize:48,overlay:temporary)
                fatalError("overwrote an existing custom row")
            } catch DockLease.Failure.active {}
            let unchanged = try preferences.read()
            precondition(unchanged == occupied && !fm.fileExists(atPath:ticket.path))
            checks += 1
        }
        try Data([1,4,8]).write(to:ticket)
        do { _ = try preferences.begin(owner:88);fatalError("corrupt recovery") } catch is DecodingError {}
        print("PASS \(checks) Dock preference, exit, pipe EOF and intervening edit scenarios in a temporary file")
    }
}
