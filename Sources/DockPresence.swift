import Foundation
import CoreGraphics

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
    static func visibleBounds() -> [CGRect] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
        return list.compactMap { record in
            guard (record[kCGWindowLayer as String] as? Int) == 0,
                  (record[kCGWindowAlpha as String] as? Double ?? 1) > 0.1,
                  (record[kCGWindowOwnerPID as String] as? pid_t) != getpid(),
                  let data = record[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation:data)
        }
    }
}
