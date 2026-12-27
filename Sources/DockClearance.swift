import AppKit
import ApplicationServices
import os

/// Cancel queued work without waiting for an AX request in another process.
private final class ClearanceRequest: Sendable {
    private let enabled = OSAllocatedUnfairLock(initialState:true)
    var active:Bool { enabled.withLock { $0 } }
    func cancel() { enabled.withLock { $0 = false } }
}

/// One observer for the active process, only while the user opts into
/// reserving space. No window images, contents, or titles are requested.
@MainActor
final class DockClearance {
    private let worker = ClearanceWorker()
    private var displayAreas = [String:WindowClearance]()
    private var observer:AXObserver?
    private var observation:ClearanceRequest?
    private var application:ClearanceRequest?
    private var owner:pid_t?
    private var pending:Task<Void,Never>?
    private var restoring = 0
    private var closing = false
    private var termination:CheckedContinuation<Void,Never>?
    private var deferredRestore = false
    private var retry:Task<Void,Never>?
    private var restoreAccess = ClearanceRequest()
    var needsRestore:Bool { !displayAreas.isEmpty || restoring > 0 || deferredRestore }
    var paused = false {
        didSet {
            guard paused != oldValue else { return }
            if paused {
                restoreAccess.cancel()
                retry?.cancel()
                disconnect()
            } else {
                restoreAccess = ClearanceRequest()
                if deferredRestore { restore(retryOnly:true) }
                connect()
            }
        }
    }

    static func coords(_ rect:CGRect) -> CGRect {
        let top = NSScreen.screens.first?.frame.maxY ?? rect.maxY
        return CGRect(x:rect.minX,y:top-rect.maxY,width:rect.width,height:rect.height)
    }
    func update(_ areas:[String:WindowClearance]) {
        guard !closing else { return }
        guard !areas.isEmpty else { release();return }
        if areas != displayAreas {
            cancelApply()
            restore()
            displayAreas = areas
        }
        // Keep the desired reservation during a temporary loss of permission.
        // A re-grant can then reconnect even if the layout hasn't changed.
        guard !paused,AXIsProcessTrusted() else { disconnect();return }
        connect()
    }
    func connect() {
        guard !closing,!paused,!displayAreas.isEmpty else { return }
        let front = NSWorkspace.shared.frontmostApplication
        if owner == front?.processIdentifier,owner != nil { schedule();return }
        disconnect()
        guard let front,front.processIdentifier != getpid(),front.bundleIdentifier != "com.apple.systempreferences",AXIsProcessTrusted() else { return }
        let next = front.processIdentifier, request = ClearanceRequest()
        owner = next
        observation = request
        // Adding AX notifications can itself wait on the target process.
        // Only attach the source to the main loop if it is still current.
        worker.queue.async { [self] in
            guard request.active else { return }
            let target = AXUIElementCreateApplication(next)
            AXUIElementSetMessagingTimeout(target,0.07)
            var source:AXObserver?
            let status = AXObserverCreate(next,{ observer,_,_,ref in
                guard let ref else { return }
                MainActor.assumeIsolated {
                    let controller = Unmanaged<DockClearance>.fromOpaque(ref).takeUnretainedValue()
                    if controller.observer === observer { controller.schedule() }
                }
            },&source)
            guard status == .success,let source else { return }
            let ref = Unmanaged.passUnretained(self).toOpaque()
            for key in [kAXFocusedWindowChangedNotification,kAXWindowCreatedNotification,
                        kAXResizedNotification,kAXMovedNotification,kAXWindowDeminiaturizedNotification] {
                guard request.active else { return }
                AXObserverAddNotification(source,target,key as CFString,ref)
            }
            DispatchQueue.main.async { [self] in
                guard request.active else { return }
                observer = source
                CFRunLoopAddSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(source),.commonModes)
            }
        }
        schedule()
    }
    private func cancelApply() {
        pending?.cancel(); pending = nil
        application?.cancel(); application = nil
    }
    private func disconnect() {
        cancelApply()
        observation?.cancel(); observation = nil
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(observer),.commonModes) }
        observer = nil;owner = nil
    }
    private func schedule() {
        cancelApply()
        pending = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(245)) } catch { return }
            guard let self,!paused,!closing,let owner,NSWorkspace.shared.frontmostApplication?.processIdentifier == owner,
                  NSEvent.pressedMouseButtons == 0 else { return }
            let request = ClearanceRequest(),areas = displayAreas
            application = request
            worker.queue.async { [worker] in worker.apply(owner,areas:areas,request:request) }
        }
    }
    func release() {
        disconnect()
        restore()
        displayAreas = [:]
    }
    private func restore(retryOnly:Bool = false) {
        guard !displayAreas.isEmpty || (deferredRestore && (retryOnly || closing)) else { return }
        retry?.cancel()
        let displays = NSScreen.screens.map { Self.coords($0.frame) }
        let access = restoreAccess
        restoring += 1
        worker.queue.async { [worker,weak self] in
            let deferred = worker.restore(displays,access:access,retryOnly:retryOnly)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                deferredRestore = deferred
                restoring -= 1
                guard restoring == 0 else { return }
                if closing { finish();return }
                guard !paused else { return }
                if deferred && (!retryOnly || !access.active) {
                    // One bounded retry for busy apps. No polling while access is off.
                    retry = Task { [weak self] in
                        do { try await Task.sleep(for:.milliseconds(650)) } catch { return }
                        guard let self,!paused,!closing,deferredRestore else { return }
                        restore(retryOnly:true)
                    }
                }
                if retryOnly { connect() }
            }
        }
    }
    /// Termination must not outrun a pending restore, or hang on a stalled client.
    func restoreBeforeExit() async {
        closing = true
        release()
        guard restoring > 0 else { return }
        await withCheckedContinuation { done in
            termination = done
            DispatchQueue.main.asyncAfter(deadline:.now()+1.5) { [weak self] in self?.finish() }
        }
    }
    private func finish() {
        termination?.resume()
        termination = nil
    }
}

/// Only the serial queue touches the AX handles and the original frames.
/// In particular, restore cannot overtake an in-flight resize.
private final class ClearanceWorker: @unchecked Sendable {
    let queue = DispatchQueue(label:"Notchly.DockClearance",qos:.userInitiated)
    private struct Adjustment {
        let window:AXUIElement
        let before:CGRect
        let after:CGRect
    }
    private var changed:[Adjustment] = []
    // A retry must only touch windows from the previous layout, never a
    // successful adjustment made since restoration was first requested.
    private var deferred:[Adjustment] = []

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
    func apply(_ owner:pid_t,areas displayAreas:[String:WindowClearance],request:ClearanceRequest) {
        guard request.active,AXIsProcessTrusted() else { return }
        let watched = AXUIElementCreateApplication(owner)
        AXUIElementSetMessagingTimeout(watched,0.07)
        guard request.active,
              let window:AXUIElement = WindowSystem.value(kAXFocusedWindowAttribute,watched),
              let rect = frame(window),isRegular(window) else { return }
        if let i = deferred.firstIndex(where:{ CFEqual($0.window,window) }) {
            // The pending retry still owns this exact frame. A different
            // frame means the user has already changed it independently.
            if WindowClearance.same(deferred[i].after,rect) { return }
            deferred.remove(at:i)
        }
        if let i = changed.firstIndex(where:{ CFEqual($0.window,window) }) {
            if WindowClearance.same(changed[i].after,rect) { return }
            // The user moved or resized it. Forget our old ownership.
            changed.remove(at:i)
        }
        guard let region = displayAreas.values.first(where:{ $0.bounds.contains(CGPoint(x:rect.midX,y:rect.midY)) }),
              let result = region.proposed(rect) else { return }
        let moved = set(window,from:rect,to:result) {
            guard request.active,let focused:AXUIElement = WindowSystem.value(kAXFocusedWindowAttribute,watched),
                  CFEqual(window,focused),let latest = self.frame(window),WindowClearance.same(latest,rect) else { return false }
            return request.active
        }
        guard let moved,!WindowClearance.same(moved,rect) else { return }
        changed.append(.init(window:window,before:rect,after:moved))
    }
    private func set(_ window:AXUIElement,from current:CGRect,to target:CGRect,valid:() -> Bool) -> CGRect? {
        let move = target.origin != current.origin
        var writable:DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(window,kAXSizeAttribute as CFString,&writable) == .success,writable.boolValue else { return nil }
        if move {
            guard AXUIElementIsAttributeSettable(window,kAXPositionAttribute as CFString,&writable) == .success,writable.boolValue else { return nil }
        }
        // Once the first mutation succeeds, finish the pair and record the
        // resulting frame even if a release was queued during the write.
        guard valid() else { return nil }
        var size = target.size,position = target.origin
        if let sizeValue = AXValueCreate(.cgSize,&size) {
            guard AXUIElementSetAttributeValue(window,kAXSizeAttribute as CFString,sizeValue) == .success else { return nil }
        }
        if move,let positionValue = AXValueCreate(.cgPoint,&position) {
            AXUIElementSetAttributeValue(window,kAXPositionAttribute as CFString,positionValue)
        }
        return frame(window)
    }
    func restore(_ displays:[CGRect],access:ClearanceRequest,retryOnly:Bool) -> Bool {
        if !retryOnly {
            deferred.append(contentsOf:changed)
            changed.removeAll()
        }
        guard !deferred.isEmpty,access.active,AXIsProcessTrusted() else { return !deferred.isEmpty }
        let edits = deferred
        deferred.removeAll(keepingCapacity:true)
        for row in edits {
            guard access.active else { deferred.append(row);continue }
            guard displays.contains(where:{ $0.contains(CGPoint(x:row.before.midX,y:row.before.midY)) }) else { continue }
            guard let current = frame(row.window) else {
                // Distinguish a window that closed from an app that timed out.
                var role:CFTypeRef?
                if AXUIElementCopyAttributeValue(row.window,kAXRoleAttribute as CFString,&role) != .invalidUIElement {
                    deferred.append(row)
                }
                continue
            }
            guard WindowClearance.same(row.after,current) else { continue }
            guard isRegular(row.window) else { deferred.append(row);continue }
            let applied = set(row.window,from:current,to:row.before) {
                guard access.active,let latest = self.frame(row.window) else { return false }
                return access.active && WindowClearance.same(latest,row.after)
            }
            if let applied,!WindowClearance.same(applied,row.after) { continue }
            deferred.append(row)
        }
        return !deferred.isEmpty
    }
}
