import AppKit
import ApplicationServices

/// One observer for the active process, only while the user opts into
/// reserving space. No window images, contents, or titles are requested.
@MainActor
final class DockClearance {
    private struct Adjustment {
        let window:AXUIElement
        let before:CGRect
        let after:CGRect
    }
    private var changed:[Adjustment] = []
    private var displayAreas = [String:WindowClearance]()
    private var observer:AXObserver?
    private var watched:AXUIElement?
    private var owner:pid_t?
    var paused = false {
        didSet {
            guard paused != oldValue else { return }
            if paused { disconnect() } else { connect() }
        }
    }
    private var pending:Task<Void,Never>?

    static func coords(_ rect:CGRect) -> CGRect {
        let top = NSScreen.screens.first?.frame.maxY ?? rect.maxY
        return CGRect(x:rect.minX,y:top-rect.maxY,width:rect.width,height:rect.height)
    }
    func update(_ areas:[String:WindowClearance]) {
        guard !areas.isEmpty,AXIsProcessTrusted() else { release();return }
        if areas != displayAreas {
            restore()
            displayAreas = areas
        }
        connect()
    }
    func connect() {
        guard !paused,!displayAreas.isEmpty else { return }
        let next = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if owner == next,owner != nil { schedule();return }
        disconnect()
        guard let next,next != getpid(),NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "com.apple.systempreferences", AXIsProcessTrusted() else { return }
        let target = AXUIElementCreateApplication(next)
        AXUIElementSetMessagingTimeout(target,0.07)
        var source:AXObserver?
        let status = AXObserverCreate(next,{ _,_,_,ref in
            guard let ref else { return }
            MainActor.assumeIsolated {
                Unmanaged<DockClearance>.fromOpaque(ref).takeUnretainedValue().schedule()
            }
        },&source)
        if status == .success,let source {
            let ref = Unmanaged.passUnretained(self).toOpaque()
            for key in [kAXFocusedWindowChangedNotification,kAXWindowCreatedNotification,
                        kAXResizedNotification,kAXMovedNotification,kAXWindowDeminiaturizedNotification] {
                AXObserverAddNotification(source,target,key as CFString,ref)
            }
            CFRunLoopAddSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(source),.commonModes)
            observer = source
        }
        watched = target
        owner = next
        schedule()
    }
    private func disconnect() {
        pending?.cancel()
        pending = nil
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(observer),.commonModes) }
        observer = nil;watched = nil;owner = nil
    }
    private func schedule() {
        pending?.cancel()
        pending = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(245)) } catch { return }
            guard NSEvent.pressedMouseButtons == 0 else { return }
            self?.apply()
        }
    }
    func release() {
        disconnect()
        restore()
        displayAreas = [:]
    }
    private func frame(_ window:AXUIElement) -> CGRect? {
        AXUIElementSetMessagingTimeout(window,0.05)
        guard let position:AXValue = WindowSystem.value(kAXPositionAttribute,window),
              let size:AXValue = WindowSystem.value(kAXSizeAttribute,window) else { return nil }
        var p = CGPoint.zero,s = CGSize.zero
        guard AXValueGetValue(position,.cgPoint,&p),AXValueGetValue(size,.cgSize,&s) else { return nil }
        return CGRect(origin:p,size:s)
    }
    private func isRegular(_ window:AXUIElement) -> Bool {
        let subrole:String? = WindowSystem.value(kAXSubroleAttribute,window)
        let minimised:Bool? = WindowSystem.value(kAXMinimizedAttribute,window)
        let fullscreen:Bool? = WindowSystem.value("AXFullScreen",window)
        return subrole == kAXStandardWindowSubrole && minimised != true && fullscreen != true
    }
    private func apply() {
        guard !paused,let watched,let owner,NSWorkspace.shared.frontmostApplication?.processIdentifier == owner,
              let window:AXUIElement = WindowSystem.value(kAXFocusedWindowAttribute,watched),
              let rect = frame(window),isRegular(window) else { return }
        if let i = changed.firstIndex(where:{ CFEqual($0.window,window) }) {
            if WindowClearance.same(changed[i].after,rect) { return }
            // The user moved or resized it. Forget our old ownership.
            changed.remove(at:i)
        }
        guard let region = displayAreas.values.first(where:{ $0.bounds.contains(CGPoint(x:rect.midX,y:rect.midY)) }),
              let result = region.proposed(rect) else { return }
        let moved = set(window,from:rect,to:result)
        guard let moved,!WindowClearance.same(moved,rect) else { return }
        changed.append(.init(window:window,before:rect,after:moved))
    }
    private func set(_ window:AXUIElement,from current:CGRect,to target:CGRect) -> CGRect? {
        let move = target.origin != current.origin
        var writable:DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(window,kAXSizeAttribute as CFString,&writable) == .success,writable.boolValue else { return nil }
        if move {
            guard AXUIElementIsAttributeSettable(window,kAXPositionAttribute as CFString,&writable) == .success,writable.boolValue else { return nil }
        }
        var size = target.size,position = target.origin
        if let sizeValue = AXValueCreate(.cgSize,&size) {
            guard AXUIElementSetAttributeValue(window,kAXSizeAttribute as CFString,sizeValue) == .success else { return nil }
        }
        if move,let positionValue = AXValueCreate(.cgPoint,&position) {
            AXUIElementSetAttributeValue(window,kAXPositionAttribute as CFString,positionValue)
        }
        return frame(window)
    }
    private func restore() {
        guard !changed.isEmpty else { return }
        let edits = changed
        changed.removeAll()
        guard AXIsProcessTrusted() else { return }
        let displays = NSScreen.screens.map { Self.coords($0.frame) }
        for row in edits {
            guard let current = frame(row.window),WindowClearance.same(row.after,current),
                  displays.contains(where:{ $0.contains(CGPoint(x:row.before.midX,y:row.before.midY)) }),
                  isRegular(row.window) else { continue }
            _ = set(row.window,from:current,to:row.before)
        }
    }
}
