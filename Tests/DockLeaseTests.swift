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
            if changes.hidden { result.hidden = setting.hidden }
            if changes.size { result.size = setting.size }
            if changes.magnified { result.magnified = setting.magnified }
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
        try Data([1,4,8]).write(to:ticket)
        do { _ = try preferences.begin(owner:88);fatalError("corrupt recovery") } catch is DecodingError {}
        print("PASS \(checks) Dock preference, exit, pipe EOF and intervening edit scenarios in a temporary file")
    }
}
