import AppKit

/// The bar responsible for an interaction keeps that interaction. Nested
/// menus and a drag that leaves the screen must not release a sibling bar.
struct DockPresence {
    private var menus = Set<ObjectIdentifier>()
    private(set) var dragging = false
    var menu:Bool { !menus.isEmpty }
    var busy:Bool { menu || dragging }
    mutating func tracking(_ identifier:ObjectIdentifier,began:Bool,originatesHere:Bool) {
        if began {
            if originatesHere || menu { menus.insert(identifier) }
        } else { menus.remove(identifier) }
    }
    mutating func drag(_ active:Bool) { dragging = active }
    func canConceal(automatic:Bool,inside:Bool,edge:Bool,popup:Bool,keyboard:Bool) -> Bool {
        automatic && !inside && !edge && !busy && !popup && !keyboard
    }

    /// Only use bounds of visible normal windows, never app names or titles.
    /// Match each entire display separately, not a maximized window or a
    /// span across two screens. Coordinates follow the Window Server.
    static func covered(_ screens:[String:CGRect],by frames:[CGRect]) -> Set<String> {
        var result = Set<String>()
        for (id,screen) in screens where screen.width > 0 && screen.height > 0 {
            for frame in frames where abs(frame.minX-screen.minX) < 2 && abs(frame.maxX-screen.maxX) < 2 &&
                abs(frame.minY-screen.minY) < 2 && abs(frame.maxY-screen.maxY) < 2 {
                result.insert(id)
                break
            }
        }
        return result
    }
    /// The displays where an app has a Space of its own, like a video in full screen.
    /// Its window says nothing: on a MacBook with a camera it ends below the camera, where an enlarged window begins too.
    /// AppKit says nothing either, it keeps the presentation options from an app without a Dock icon.
    static func alone(_ displays:[[String:Any]],on screens:Set<String>) -> Set<String> {
        var result = Set<String>()
        for display in displays {
            guard let space = display["Current Space"] as? [String:Any],space["type"] as? Int == 4,
                  let name = display["Display Identifier"] as? String else { continue }
            if screens.contains(name) { result.insert(name) }
            // Displays without separate Spaces share one, and macOS turns the others black.
            else if name == "Main" { result.formUnion(screens) }
        }
        return result
    }
    /// What the window server knows about the Spaces of every display. Empty if this macOS doesn't tell.
    static func spaces() -> [[String:Any]] { server?() ?? [] }
    private static let server:(()->[[String:Any]])? = {
        typealias Connection = @convention(c) () -> Int32
        typealias Copy = @convention(c) (Int32) -> Unmanaged<CFArray>?
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",RTLD_LAZY),
              let main = dlsym(library,"SLSMainConnectionID"),let copy = dlsym(library,"SLSCopyManagedDisplaySpaces") else { return nil }
        let connection = unsafeBitCast(main,to:Connection.self),list = unsafeBitCast(copy,to:Copy.self)
        return { list(connection())?.takeRetainedValue() as? [[String:Any]] ?? [] }
    }()

    /// Only windows that could fill one of the displays, and only from apps that have an icon in the Dock.
    /// Mission Control, the lock screen and tools that dim the desktop lay windows of the same size over everything.
    static func visibleBounds(_ displays:[CGRect]) -> [CGRect] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
        return list.compactMap { record in
            guard (record[kCGWindowLayer as String] as? Int) == 0,
                  (record[kCGWindowAlpha as String] as? Double ?? 1) > 0.1,
                  (record[kCGWindowOwnerPID as String] as? pid_t) != getpid(),
                  let data = record[kCGWindowBounds as String] as? NSDictionary,let frame = CGRect(dictionaryRepresentation:data),
                  displays.contains(where:{ frame.width > $0.width-2 && frame.height > $0.height-2 }),
                  let owner = record[kCGWindowOwnerPID as String] as? pid_t,
                  NSRunningApplication(processIdentifier:owner)?.activationPolicy == .regular else { return nil }
            return frame
        }
    }
}

/// One probe at 240 ms and its 600 ms follow-up cover a burst of clicks.
/// Space, display and activation changes always restart the transition checks.
struct DockDisplayProbe {
    private var started:TimeInterval?
    mutating func begin(at now:TimeInterval,click:Bool) -> Bool {
        if click,let started,now >= started,now-started < 0.8 { return false }
        started = now
        return true
    }
}
