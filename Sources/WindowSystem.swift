import AppKit
import ScreenCaptureKit

/// Everything kept by the switcher is scoped to a presentation. No thumbnail
/// is saved, put on the pasteboard or taken before Screen Recording is granted.
enum WindowSystem {
    static func read(_ apps: [NSRunningApplication]) -> [DesktopWindow] {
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
        let rest = apps.filter { !seen.contains($0.processIdentifier) }.map {
            DesktopWindow(pid:$0.processIdentifier,title:"",application:$0.localizedName ?? "",frame:.zero,hidden:$0.isHidden)
        }
        return rows.filter(\.current)+rows.filter { !$0.current }+rest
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
    static func entries(_ pid:pid_t) -> [(AXUIElement,DesktopWindow.Candidate)] {
        guard AXIsProcessTrusted() else { return [] }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.11)
        guard let rows:[AXUIElement] = value(kAXWindowsAttribute,app) else { return [] }
        return rows.prefix(80).compactMap { elem in
            AXUIElementSetMessagingTimeout(elem,0.10)
            guard let position: AXValue = value(kAXPositionAttribute,elem), let size:AXValue = value(kAXSizeAttribute,elem) else { return nil }
            var p = CGPoint.zero, s = CGSize.zero
            guard AXValueGetValue(position,.cgPoint,&p),AXValueGetValue(size,.cgSize,&s) else { return nil }
            return (elem,.init(title:value(kAXTitleAttribute,elem) ?? "",frame:.init(origin:p,size:s),
                               minimized:value(kAXMinimizedAttribute,elem) ?? false))
        }
    }
    static func updated(_ windows:[DesktopWindow]) -> [DesktopWindow] {
        guard AXIsProcessTrusted() else { return windows }
        let start = ProcessInfo.processInfo.systemUptime
        var infos: [pid_t:[DesktopWindow.Candidate]] = [:]
        var rows = windows
        for i in rows.indices where !rows[i].current || rows[i].title.isEmpty {
            guard !Task.isCancelled,ProcessInfo.processInfo.systemUptime-start < 1.3 else { break }
            let w = rows[i]
            guard w.number != nil else { continue }
            if infos[w.pid] == nil { infos[w.pid] = entries(w.pid).map(\.1) }
            guard let candidates = infos[w.pid],let j = w.match(candidates,allowSingle:false) else { continue }
            rows[i].minimized = candidates[j].minimized
            if rows[i].title.isEmpty { rows[i].title = candidates[j].title }
        }
        return rows
    }

    enum Operation { case raise, close, minimize, quit }
    @MainActor static func perform(_ command:Operation,_ item:DesktopWindow) async -> Bool {
        guard let app = NSRunningApplication(processIdentifier:item.pid),app != NSRunningApplication.current,!app.isTerminated else { return false }
        if command == .quit { return app.bundleIdentifier != "com.apple.finder" && app.terminate() }
        if command == .raise {
            if app.isHidden { app.unhide() }
            app.activate(options:[])
            guard item.number != nil && AXIsProcessTrusted() else { return true }
        }
        guard AXIsProcessTrusted(), item.number != nil else { return false }
        return await Task.detached(priority:.userInitiated) {
            let pairs = entries(item.pid)
            guard let i = item.match(pairs.map(\.1),allowSingle:command == .raise) else { return false }
            let (window,meta) = pairs[i]
            switch command {
            case .raise:
                if meta.minimized { AXUIElementSetAttributeValue(window,kAXMinimizedAttribute as CFString,kCFBooleanFalse) }
                AXUIElementSetAttributeValue(window,kAXMainAttribute as CFString,kCFBooleanTrue)
                return AXUIElementPerformAction(window,kAXRaiseAction as CFString) == .success
            case .minimize:
                return AXUIElementSetAttributeValue(window,kAXMinimizedAttribute as CFString,meta.minimized ? kCFBooleanFalse:kCFBooleanTrue) == .success
            case .close:
                guard let b:AXUIElement = value(kAXCloseButtonAttribute,window) else { return false }
                return AXUIElementPerformAction(b,kAXPressAction as CFString) == .success
            case .quit: return false
            }
        }.value
    }

    static func badges(_ paths:[String:pid_t]) -> [pid_t:String] {
        guard AXIsProcessTrusted(),let process = NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock").first else { return [:] }
        let app = AXUIElementCreateApplication(process.processIdentifier)
        AXUIElementSetMessagingTimeout(app,0.10)
        guard let groups:[AXUIElement] = value(kAXChildrenAttribute,app) else { return [:] }
        var result: [pid_t:String] = [:]
        for group in groups {
            guard let items:[AXUIElement] = value(kAXChildrenAttribute,group) else { continue }
            for item in items.prefix(160) {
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
    @Published private(set) var images: [CGWindowID:NSImage] = [:]
    let enabled: Bool
    init(_ enabled:Bool) { self.enabled = enabled && CGPreflightScreenCaptureAccess() }
    func load(_ item: DesktopWindow) {
        guard enabled,item.current,let id = item.number,images[id] == nil,tasks[id] == nil else { return }
        if content == nil {
            content = Task {
                guard let source = try? await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true) else { return [:] }
                return Dictionary(source.windows.map { ($0.windowID,$0) },uniquingKeysWith:{ a,_ in a })
            }
        }
        let source = content
        tasks[id] = Task { [weak self] in
            guard let window = await source?.value[id],!Task.isCancelled,
                  window.owningApplication?.processID == item.pid else { return }
            let filter = SCContentFilter(desktopIndependentWindow:window)
            let setup = SCStreamConfiguration()
            let scale = min(1,550/max(1,max(window.frame.width,window.frame.height)))
            setup.width = max(2,Int(window.frame.width*scale))
            setup.height = max(2,Int(window.frame.height*scale))
            setup.ignoreShadowsSingleWindow = true
            setup.showsCursor = false
            setup.shouldBeOpaque = false
            guard let image = try? await SCScreenshotManager.captureImage(contentFilter:filter,configuration:setup),
                  let self,!Task.isCancelled else { return }
            if images.count >= 36,let key = images.keys.first { images[key] = nil; tasks[key] = nil }
            images[id] = NSImage(cgImage:image,size:.zero)
            tasks[id] = nil
        }
    }
    func clear() {
        content?.cancel(); content = nil
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll(); images.removeAll()
    }
}
