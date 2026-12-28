import AppKit

/// Resolve only the slots Notchly already chose to display. Ignore temporary
/// drag previews, overflow items and accessories with no native destination.
@MainActor
struct NativeDockTargets {
    let plan:NativeDockLayout.Plan?
    let running:[NativeDockLayout.Tile]

    init(_ layout:DockLayout,display:CGRect,apps:[NSRunningApplication]) {
        var slots = [NativeDockLayout.Tile](),live = [NativeDockLayout.Tile]()
        var represented = Set<pid_t>(),paths = Set<String>()
        for (i,slot) in layout.slots.enumerated() {
            guard let path = slot.appPath else { continue }
            let app = slot.app
            if let app,app.activationPolicy != .regular || app.isTerminated { continue }
            var url = app?.bundleURL ?? URL(fileURLWithPath:path,isDirectory:true)
            if url.path.contains("/AppTranslocation/"),let id = app?.bundleIdentifier,
               let original = NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) {
                url = original
            }
            let key = url.standardizedFileURL.path
            guard url.pathExtension.lowercased() == "app",paths.insert(key).inserted else { continue }
            let entry = NativeDockLayout.App(path:key,identifier:app?.bundleIdentifier)
            let tile = NativeDockLayout.Tile(app:entry,frame:layout.geometry.anchor(i))
            slots.append(tile)
            if let app {
                represented.insert(app.processIdentifier)
                live.append(tile)
            }
        }
        let extra = apps.filter {
            !$0.isTerminated && $0.activationPolicy == .regular && $0.bundleIdentifier != "com.apple.finder" &&
            !represented.contains($0.processIdentifier)
        }.count
        let geometry = layout.geometry
        plan = .init(targets:slots,edge:geometry.edge,display:display,step:geometry.unit+geometry.gap,extra:extra)
        running = live
    }
}

/// Only the Dock's accessibility hierarchy is queried. No window content,
/// screen capture, global input monitor, or per-frame polling is involved.
enum NativeDockReader {
    static func read(pid:pid_t,top:CGFloat,edge:DockEdge) -> NativeDockLayout? {
        guard !Task.isCancelled,AXIsProcessTrusted() else { return nil }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.6
        func active() -> Bool { !Task.isCancelled && ProcessInfo.processInfo.systemUptime < deadline }
        let dock = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(dock,0.075)
        guard let groups:[AXUIElement] = WindowSystem.value(kAXChildrenAttribute,dock) else { return nil }
        var tiles = [NativeDockLayout.Tile]()
        for group in groups.prefix(8) {
            guard active() else { return nil }
            AXUIElementSetMessagingTimeout(group,0.075)
            guard let children:[AXUIElement] = WindowSystem.value(kAXChildrenAttribute,group) else { continue }
            for tile in children.prefix(192) {
                guard active() else { return nil }
                AXUIElementSetMessagingTimeout(tile,0.075)
                guard let role:String = WindowSystem.value(kAXSubroleAttribute,tile),
                      role == "AXApplicationDockItem",
                      let url:URL = WindowSystem.value(kAXURLAttribute,tile),url.isFileURL,
                      let position:AXValue = WindowSystem.value(kAXPositionAttribute,tile),
                      let size:AXValue = WindowSystem.value(kAXSizeAttribute,tile) else { continue }
                var p = CGPoint.zero,s = CGSize.zero
                guard AXValueGetValue(position,.cgPoint,&p),AXValueGetValue(size,.cgSize,&s),
                      s.width > 0,s.height > 0,p.x.isFinite,p.y.isFinite else { continue }
                let frame = CGRect(x:p.x,y:top-p.y-s.height,width:s.width,height:s.height)
                let app = NativeDockLayout.App(path:url.standardizedFileURL.path,identifier:Bundle(url:url)?.bundleIdentifier)
                tiles.append(.init(app:app,frame:frame))
            }
        }
        guard active(),!tiles.isEmpty,AXIsProcessTrusted() else { return nil }
        return NativeDockLayout(edge:edge,tiles:tiles)
    }
}

@MainActor
final class NativeDockMonitor {
    struct Request:Equatable,Sendable {
        let pid:pid_t
        let apps:[pid_t]
        let display:CGRect
        let edge:DockEdge
        let plan:NativeDockLayout.Plan
    }
    private var request:Request?
    private var pending:Task<Void,Never>?
    private(set) var row:NativeDockLayout?
    private(set) var unavailable = false
    func stop() {
        pending?.cancel()
        pending = nil
        request = nil
        row = nil
        unavailable = false
    }
    func refresh(_ next:Request,changed:@escaping () -> Void) {
        guard next != request else { return }
        pending?.cancel()
        row = nil
        request = next
        unavailable = false
        pending = Task { [weak self] in
            // A launch notification often precedes the Dock tile and its
            // entrance animation. Accept only two stable measurements.
            var previous:NativeDockLayout?
            for delay in [120,220,400,650,1000,1600,2200] {
                do { try await Task.sleep(for:.milliseconds(delay)) } catch { return }
                let fetch = Task.detached(priority:.utility) {
                    NativeDockReader.read(pid:next.pid,top:next.display.maxY,edge:next.edge)
                }
                let result = await withTaskCancellationHandler { await fetch.value } onCancel:{ fetch.cancel() }
                guard !Task.isCancelled,let self,request == next else { return }
                if let result,result == previous {
                    if row != result { row = result;changed() }
                    return
                }
                previous = result
            }
            guard !Task.isCancelled,let self,request == next else { return }
            row = nil
            unavailable = true
            changed()
        }
    }
}
