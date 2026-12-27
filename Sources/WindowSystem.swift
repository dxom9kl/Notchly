import AppKit
import ScreenCaptureKit

/// Everything kept by the switcher is scoped to a presentation. No thumbnail
/// is saved, put on the pasteboard or taken before Screen Recording is granted.
enum WindowSystem {
    static func read(_ apps: [NSRunningApplication],inventoryOnly:Bool = false) -> [DesktopWindow] {
        guard !apps.isEmpty,!Task.isCancelled else { return [] }
        let byPID = Dictionary(apps.map { ($0.processIdentifier,$0) },uniquingKeysWith:{ a,_ in a })
        let list = CGWindowListCopyWindowInfo([.optionAll,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
        var seen = Set<pid_t>()
        var rows: [DesktopWindow] = []
        for info in list {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,let app = byPID[pid],
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  info[kCGWindowLayer as String] as? Int == 0, (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.07,
                  let rect = (info[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation:$0) }),
                  rect.width > 80,rect.height > 48 else { continue }
            let shown = info[kCGWindowIsOnscreen as String] as? Bool == true
            let title = info[kCGWindowName as String] as? String ?? ""
            seen.insert(pid)
            rows.append(.init(pid:pid,number:id,title:title,application:app.localizedName ?? "",frame:rect,
                              hidden:app.isHidden,current:shown))
        }
        // Counts and accessory discovery need no placeholders.
        if inventoryOnly || Task.isCancelled { return rows }
        let recent = Dictionary(apps.enumerated().map { ($1.processIdentifier,$0) },uniquingKeysWith:{ a,_ in a })
        let rest = apps.filter { !seen.contains($0.processIdentifier) }.map {
            DesktopWindow(pid:$0.processIdentifier,title:"",application:$0.localizedName ?? "",frame:.zero,hidden:$0.isHidden)
        }
        // Filtering preserves the front-to-back ordering of the on-screen
        // windows from this snapshot. A second read can mix two Spaces.
        let visible = rows.filter(\.current)
        let others = rows.filter { !$0.current }.enumerated().sorted {
            let a = recent[$0.element.pid] ?? .max,b = recent[$1.element.pid] ?? .max
            return a == b ? $0.offset < $1.offset:a < b
        }.map(\.element)
        return visible+others+rest
    }
    @MainActor static func display(_ screen:NSScreen) -> CGRect {
        let f = screen.frame
        return .init(x:f.minX,y:(NSScreen.screens.first?.frame.maxY ?? f.maxY)-f.maxY,width:f.width,height:f.height)
    }
    static func value<T>(_ k: String,_ element:AXUIElement) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element,k as CFString,&v) == .success else { return nil }
        return v as? T
    }
    private static let windowNumber = dlsym(UnsafeMutableRawPointer(bitPattern:-2),"_AXUIElementGetWindow").map {
        unsafeBitCast($0,to:(@convention(c) (AXUIElement,UnsafeMutablePointer<CGWindowID>) -> AXError).self)
    }
    private static func number(_ element:AXUIElement) -> CGWindowID? {
        var id = CGWindowID(0)
        return windowNumber?(element,&id) == .success && id != 0 ? id:nil
    }
    static func entries(_ pid:pid_t,deadline:TimeInterval = .infinity) -> [(AXUIElement,DesktopWindow.Candidate)] {
        guard !Task.isCancelled,ProcessInfo.processInfo.systemUptime < deadline,AXIsProcessTrusted() else { return [] }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.11)
        guard let rows:[AXUIElement] = value(kAXWindowsAttribute,app) else { return [] }
        var result: [(AXUIElement,DesktopWindow.Candidate)] = []
        for elem in rows.prefix(80) {
            guard !Task.isCancelled,ProcessInfo.processInfo.systemUptime < deadline else { break }
            AXUIElementSetMessagingTimeout(elem,0.10)
            guard let position: AXValue = value(kAXPositionAttribute,elem), let size:AXValue = value(kAXSizeAttribute,elem) else { continue }
            var p = CGPoint.zero, s = CGSize.zero
            guard AXValueGetValue(position,.cgPoint,&p),AXValueGetValue(size,.cgSize,&s) else { continue }
            result.append((elem,.init(title:value(kAXTitleAttribute,elem) ?? "",frame:.init(origin:p,size:s),
                               minimized:value(kAXMinimizedAttribute,elem) ?? false,number:number(elem))))
        }
        return result
    }
    private typealias SpacesOf = @convention(c) (UInt32,Int32,CFArray) -> Unmanaged<CFArray>?
    private static let spacesOf = dlsym(UnsafeMutableRawPointer(bitPattern:-2),"CGSCopySpacesForWindows").map { unsafeBitCast($0,to:SpacesOf.self) }
    private static let connection = dlsym(UnsafeMutableRawPointer(bitPattern:-2),"CGSMainConnectionID").map { unsafeBitCast($0,to:(@convention(c) () -> UInt32).self)() }
    /// Whether a window stands on another desktop. The 6 leaves out the desktops on the screen.
    static func elsewhere(_ id:CGWindowID) -> Bool {
        guard let spacesOf,let connection else { return true }
        return (spacesOf(connection,6,[NSNumber(value:id)] as CFArray)?.takeRetainedValue() as? [Any])?.isEmpty == false
    }
    static func updated(_ windows:[DesktopWindow]) -> [DesktopWindow] {
        guard AXIsProcessTrusted() else { return windows }
        let start = ProcessInfo.processInfo.systemUptime
        var infos: [pid_t:[DesktopWindow.Candidate]] = [:]
        var rows = windows
        var closed = Set<String>()
        for i in rows.indices where !rows[i].current || rows[i].title.isEmpty {
            guard !Task.isCancelled,ProcessInfo.processInfo.systemUptime-start < 1.3 else { break }
            let w = rows[i]
            guard let id = w.number else { continue }
            if infos[w.pid] == nil {
                let details = entries(w.pid,deadline:start+1.3)
                // An incomplete read is not evidence that a window closed.
                guard !Task.isCancelled,ProcessInfo.processInfo.systemUptime-start < 1.3 else { break }
                infos[w.pid] = details.map(\.1)
            }
            guard let candidates = infos[w.pid],let j = w.match(candidates,allowSingle:false) else {
                // Unknown to Accessibility and on no other desktop: closed, but the app keeps it.
                if !w.current,!w.hidden,!elsewhere(id) { closed.insert(w.id) }
                continue
            }
            rows[i].minimized = candidates[j].minimized
            if rows[i].title.isEmpty { rows[i].title = candidates[j].title }
        }
        guard !closed.isEmpty else { return rows }
        rows.removeAll { closed.contains($0.id) }
        // The app itself stays in the list.
        var left = Set(rows.map(\.pid))
        for w in windows where left.insert(w.pid).inserted {
            rows.append(.init(pid:w.pid,title:"",application:w.application,frame:.zero,hidden:w.hidden))
        }
        return rows
    }

    // Forward cancellation into slow WindowServer / AX reads. A superseded
    // activation must not bring its app back after a newer selection.
    private static func background<T:Sendable>(_ body:@escaping @Sendable () -> T) async -> T {
        let task = Task.detached(priority:.userInitiated,operation:body)
        return await withTaskCancellationHandler { await task.value } onCancel:{ task.cancel() }
    }

    enum Operation { case raise, close, minimize, quit }
    @MainActor static func perform(_ command:Operation,_ item:DesktopWindow,allowAX:Bool = true,changed:((DesktopWindow) -> Void)? = nil) async -> Bool {
        guard !Task.isCancelled,let app = NSRunningApplication(processIdentifier:item.pid),app != NSRunningApplication.current,!app.isTerminated else { return false }
        if command == .quit { return app.bundleIdentifier != "com.apple.finder" && app.terminate() }
        if item.number == nil {
            guard command == .raise,forward(app) else { return false }
            // An app without a window is asked for one, like a click in the Dock does.
            if let url = app.bundleURL { _ = try? await NSWorkspace.shared.openApplication(at:url,configuration:.init()) }
            return true
        }
        // A delayed AX result or a closed preview must never make a
        // neighboring window the target. Resolve the window server identity
        // again before activation as well as close and minimize.
        let rows = await background { read([app]) }
        guard var live = rows.first(where:{ $0.id == item.id }),!app.isTerminated,!Task.isCancelled else { return false }
        if live.title.isEmpty { live.title = item.title }
        live.minimized = item.minimized
        guard allowAX,AXIsProcessTrusted() else {
            // Without access macOS brings the last window of the app forward.
            return command == .raise && forward(app)
        }
        let target = live
        let deadline = ProcessInfo.processInfo.systemUptime + 1.3
        let outcome = await background { () -> (success:Bool,changed:Bool) in
            let pairs = entries(target.pid,deadline:deadline)
            guard !Task.isCancelled,ProcessInfo.processInfo.systemUptime < deadline,
                  let i = target.match(pairs.map(\.1),allowSingle:false),
                  !app.isTerminated,!Task.isCancelled else { return (false,false) }
            let (window,meta) = pairs[i]
            switch command {
            case .raise:
                if meta.minimized {
                    guard AXUIElementSetAttributeValue(window,kAXMinimizedAttribute as CFString,kCFBooleanFalse) == .success else { return (false,false) }
                }
                guard !Task.isCancelled else { return (false,false) }
                let main = AXUIElementSetAttributeValue(window,kAXMainAttribute as CFString,kCFBooleanTrue)
                guard !Task.isCancelled else { return (false,false) }
                let raised = AXUIElementPerformAction(window,kAXRaiseAction as CFString) == .success || main == .success
                return (raised,raised && meta.minimized && target.minimized)
            case .minimize:
                // If an external action won the race, don't undo it.
                guard meta.minimized == target.minimized else { return (true,false) }
                let applied = AXUIElementSetAttributeValue(window,kAXMinimizedAttribute as CFString,meta.minimized ? kCFBooleanFalse:kCFBooleanTrue) == .success
                return (applied,applied)
            case .close:
                guard let b:AXUIElement = value(kAXCloseButtonAttribute,window) else { return (false,false) }
                return (AXUIElementPerformAction(b,kAXPressAction as CFString) == .success,false)
            case .quit: return (false,false)
            }
        }
        guard !Task.isCancelled,!app.isTerminated else { return false }
        let success = outcome.success
        if outcome.changed && !Task.isCancelled { changed?(target) }
        guard command == .raise else { return success }
        guard !Task.isCancelled,forward(app) else { return false }
        // Accessibility lists only windows of this desktop. Going to the app brings its desktop, and there the window can be found.
        let retryDeadline = ProcessInfo.processInfo.systemUptime + 1.3
        for _ in 0..<12 where !success {
            do { try await Task.sleep(for:.milliseconds(90)) } catch { return false }
            guard !Task.isCancelled,!app.isTerminated,ProcessInfo.processInfo.systemUptime < retryDeadline else { break }
            guard app.isActive else { continue }
            let raised = await background { () -> Bool in
                let pairs = entries(target.pid,deadline:retryDeadline)
                guard !Task.isCancelled,ProcessInfo.processInfo.systemUptime < retryDeadline,
                      let i = target.match(pairs.map(\.1),allowSingle:false),app.isActive,!Task.isCancelled else { return false }
                return AXUIElementPerformAction(pairs[i].0,kAXRaiseAction as CFString) == .success
            }
            if raised { break }
        }
        return true
    }
    @MainActor private static func forward(_ app:NSRunningApplication) -> Bool {
        if app.isHidden { app.unhide() }
        return app.activate(options:[])
    }

    static func badges(_ paths:[String:pid_t]) -> [pid_t:String] {
        guard !paths.isEmpty,!Task.isCancelled,AXIsProcessTrusted(),let process = NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock").first else { return [:] }
        let app = AXUIElementCreateApplication(process.processIdentifier)
        AXUIElementSetMessagingTimeout(app,0.10)
        guard let groups:[AXUIElement] = value(kAXChildrenAttribute,app) else { return [:] }
        var result: [pid_t:String] = [:]
        for group in groups {
            guard !Task.isCancelled else { return [:] }
            guard let items:[AXUIElement] = value(kAXChildrenAttribute,group) else { continue }
            for item in items.prefix(160) {
                guard !Task.isCancelled else { return [:] }
                guard let url:URL = value(kAXURLAttribute,item),let pid = paths[url.path],
                      let text:String = value("AXStatusLabel",item), !text.isEmpty else { continue }
                result[pid] = DockStatusBadge.display(text)
            }
        }
        return result
    }
}

@MainActor
final class WindowImages: ObservableObject {
    private var content: Task<[CGWindowID:SCWindow],Never>?
    private var tasks = [CGWindowID:Task<Void,Never>]()
    private var demand = PreviewDemand()
    private var owners = [CGWindowID:pid_t]()
    @Published private(set) var images: [CGWindowID:NSImage] = [:]
    private(set) var enabled: Bool
    init(_ enabled:Bool,preview:[CGWindowID:NSImage] = [:]) {
        self.enabled = preview.isEmpty && enabled && CGPreflightScreenCaptureAccess()
        images = preview
    }
    func load(_ item: DesktopWindow) {
        guard enabled,item.current,let id = item.number,owners[id] == nil || owners[id] == item.pid else { return }
        owners[id] = item.pid
        demand.show(id)
        pump()
    }
    func release(_ item:DesktopWindow) {
        guard enabled,item.current,let id = item.number else { return }
        demand.hide(id)
        if !demand.wanted(id),!demand.loading.contains(id),images[id] == nil { owners[id] = nil }
    }
    private func pump() {
        while enabled,let id = demand.next() {
            tasks[id] = Task { [weak self] in
                // A fast pass across a strip should not capture every window.
                do { try await Task.sleep(for:.milliseconds(42)) } catch { return }
                guard let self,!Task.isCancelled else { return }
                guard demand.wanted(id),let pid = owners[id] else { finish(id,nil);return }
                guard CGPreflightScreenCaptureAccess() else { clear();return }
                if content == nil {
                    content = Task {
                        guard let source = try? await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true) else { return [:] }
                        return Dictionary(source.windows.map { ($0.windowID,$0) },uniquingKeysWith:{ a,_ in a })
                    }
                }
                guard let window = await content?.value[id],!Task.isCancelled,demand.wanted(id),
                      window.owningApplication?.processID == pid else { finish(id,nil);return }
                let filter = SCContentFilter(desktopIndependentWindow:window)
                let setup = SCStreamConfiguration()
                let scale = min(1,620/max(1,max(window.frame.width,window.frame.height)))
                setup.width = max(2,Int(window.frame.width*scale))
                setup.height = max(2,Int(window.frame.height*scale))
                setup.ignoreShadowsSingleWindow = true
                setup.showsCursor = false
                setup.shouldBeOpaque = false
                let result = try? await SCScreenshotManager.captureImage(contentFilter:filter,configuration:setup)
                guard !Task.isCancelled else { return }
                finish(id,result)
            }
        }
    }
    private func finish(_ id:CGWindowID,_ image:CGImage?) {
        tasks[id] = nil
        guard enabled else { return }
        let expired = demand.finish(id,received:image != nil)
        if let expired { images[expired] = nil;owners[expired] = nil }
        if let image,demand.wanted(id) { images[id] = NSImage(cgImage:image,size:.zero) }
        else { owners[id] = nil }
        pump()
    }
    func clear() {
        enabled = false
        content?.cancel(); content = nil
        tasks.values.forEach { $0.cancel() }
        demand.reset()
        owners.removeAll();tasks.removeAll();images.removeAll()
    }
}
