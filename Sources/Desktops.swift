import AppKit

/// Windows that belong on every desktop (macOS calls them Spaces). AppKit asks the window server for that once, and macOS may
/// forget some desktops afterwards, for example when its own Dock starts again or while the Mac is being unlocked.
/// Such a window stays on a single desktop for good. Ordering it out and in doesn't help, only adding it to the others does.
enum Desktops {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Of = @convention(c) (Int32,Int32,CFArray) -> Unmanaged<CFArray>?
    private typealias Add = @convention(c) (Int32,CFArray,CFArray) -> Void
    private static let server:(id:Int32,of:Of,add:Add)? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",RTLD_LAZY),
              let main = dlsym(library,"SLSMainConnectionID"),let of = dlsym(library,"SLSCopySpacesForWindows"),
              let add = dlsym(library,"SLSAddWindowsToSpaces") else { return nil }
        return (unsafeBitCast(main,to:Connection.self)(),unsafeBitCast(of,to:Of.self),unsafeBitCast(add,to:Add.self))
    }()

    /// The desktops that a window has lost, on the displays where it still has one.
    static func missing(_ window:Set<Int>,from displays:[[String:Any]]) -> [Int] {
        displays.flatMap { display -> [Int] in
            let all = (display["Spaces"] as? [[String:Any]] ?? []).compactMap { $0["ManagedSpaceID"] as? Int }
            return window.isDisjoint(with:all) ? []:all.filter { !window.contains($0) }
        }
    }
    static func join(_ window:Int) {
        guard window > 0,let server else { return }
        let number = [NSNumber(value:window)] as CFArray
        guard let now = server.of(server.id,7,number)?.takeRetainedValue() as? [Int] else { return }
        let lost = missing(Set(now),from:DockPresence.spaces())
        if !lost.isEmpty { server.add(server.id,number,lost.map(NSNumber.init(value:)) as CFArray) }
    }
}

extension NSWindow {
    /// Costs a tenth of a millisecond of the processor and does nothing for a window that is where it should be.
    func joinDesktops() {
        guard isVisible,collectionBehavior.contains(.canJoinAllSpaces) else { return }
        Desktops.join(windowNumber)
    }
}
