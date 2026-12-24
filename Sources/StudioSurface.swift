import ScreenCaptureKit
import AppKit
import SwiftUI

/// ScreenCaptureKit consumes a source rectangle in display points.
/// Keep the user selection, pixel scale and display identity together.
@MainActor
struct StudioSurface {
    let filter:SCContentFilter
    let display:StudioDisplay
    let area:CGRect
    let width:Int
    let height:Int

    /// `visible` are windows of Notchly that belong to the screen for its user, like the Dock. Everything else of it stays out.
    static func open(_ selection:StudioSelection,keeping visible:Set<CGWindowID> = []) async throws -> Self {
        guard !selection.multiple,selection.display.number != 0,selection.display.local.contains(selection.area),
              selection.area.width >= 6,selection.area.height >= 10 else { throw SurfaceError.small }
        let available = try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true)
        guard let target = available.displays.first(where:{ $0.displayID == selection.display.number }),
              let screen = NSScreen.screens.first(where:{
                  $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID == selection.display.number
              }),screen.frame == selection.display.frame else { throw SurfaceError.changed }
        let us = available.applications.filter { $0.processID == getpid() }
        // Never start a live capture if we cannot exclude the controls,
        // camera preview and future windows owned by this process.
        guard !us.isEmpty else { throw SurfaceError.changed }
        let kept = available.windows.filter { visible.contains($0.windowID) && $0.owningApplication?.processID == getpid() }
        let filter = SCContentFilter(display:target,excludingApplications:us,exceptingWindows:kept)
        let size = selection.image.studioSize
        guard abs(CGFloat(filter.pointPixelScale)-selection.display.scale) < 0.02,
              abs(size.width-selection.area.width*selection.display.scale) < 2,
              abs(size.height-selection.area.height*selection.display.scale) < 2 else { throw SurfaceError.changed }
        return Self(filter:filter,display:selection.display,area:selection.area,width:Int(size.width),height:Int(size.height))
    }
    func configuration() -> SCStreamConfiguration {
        let options = SCStreamConfiguration()
        options.sourceRect = area
        options.width = width;options.height = height
        options.showsCursor = false;options.colorSpaceName = CGColorSpace.sRGB
        options.captureResolution = .best
        return options
    }
    func frame() async throws -> CGImage {
        try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:configuration())
    }
}

enum SurfaceError:LocalizedError {
    case small,changed,target,scroll,disk,empty,denied,format
    var errorDescription:String? {
        switch self {
        case .small:tr("Вибери більшу область на одному екрані.","Select a larger area on one display.","Выбери область побольше на одном экране.")
        case .changed:tr("Екран змінився. Вибери область заново.","Display changed. Select the region again.","Экран изменился. Выбери область заново.")
        case .target:tr("Вікно змінилося або перекрите. Доступні попередні кадри.","Window changed or is covered. Earlier frames are available.",
                        "Окно изменилось или перекрыто. Предыдущие кадры доступны.")
        case .scroll:tr("Виділи область прокрутки в одному вікні.","Select the scrolling area in one window.","Выдели прокручиваемую область в одном окне.")
        case .disk:tr("Замало місця на диску.","Low disk space.","Мало места на диске.")
        case .empty:tr("Немає готових кадрів.","No frames received.","Не получено ни одного кадра.")
        case .denied:tr("Перевір доступ у системних параметрах.","Check the permission in System Settings.","Проверь доступ в Системных настройках.")
        case .format:tr("Цей формат недоступний. Зменш розмір кадру або частоту.",
                        "Format unavailable. Choose a smaller frame or lower frame rate.","Формат недоступен. Уменьши размер или частоту кадров.")
        }
    }
}

struct StudioPlacement {
    static func controls(_ size:CGSize,near frame:CGRect,on screen:CGRect,preferRight:Bool = true) -> CGRect {
        let gap:CGFloat = 13
        let extra = screen.insetBy(dx:8,dy:8)
        let right = CGPoint(x:frame.maxX+gap,y:max(extra.minY,min(frame.maxY-size.height,extra.maxY-size.height)))
        let left = CGPoint(x:frame.minX-gap-size.width,y:right.y)
        let bottom = CGPoint(x:max(extra.minX,min(frame.midX-size.width/2,extra.maxX-size.width)),y:frame.minY-gap-size.height)
        let top = CGPoint(x:bottom.x,y:frame.maxY+gap)
        let inside = CGPoint(x:frame.maxX-size.width-gap,y:right.y-gap)
        let attempts = preferRight ? [right,left,bottom,top,inside]:[bottom,top,right,left,inside]
        let start = attempts.first { extra.contains(CGRect(origin:$0,size:size)) } ?? inside
        return CGRect(x:max(extra.minX,min(start.x,extra.maxX-size.width)),
                      y:max(extra.minY,min(start.y,extra.maxY-size.height)),width:size.width,height:size.height)
    }
}

final class StudioFloatingPanel:NSPanel {
    var listens = false
    var keys:((NSEvent)->Bool)?
    override var canBecomeKey:Bool { listens }
    override var canBecomeMain:Bool { false }
    override func keyDown(with event:NSEvent) {
        if keys?(event) != true { super.keyDown(with:event) }
    }
    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        if event.type == .keyDown,keys?(event) == true { return true }
        return super.performKeyEquivalent(with:event)
    }
    init<V:View>(frame:CGRect,content:V,ignores:Bool = false,key:Bool = false) {
        super.init(contentRect:frame,styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:false)
        listens = key;isOpaque = false;isReleasedWhenClosed = false
        hidesOnDeactivate = false;ignoresMouseEvents = ignores
        acceptsMouseMovedEvents = true;isMovableByWindowBackground = !ignores
        animationBehavior = .none;backgroundColor = .clear;hasShadow = !ignores
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle,.stationary]
        let host = NSHostingView(rootView:content.environment(\.colorScheme,.dark))
        host.sizingOptions = [];host.frame.size = frame.size
        contentView = host;setFrame(frame,display:false)
    }
    static func border(_ frame:CGRect,color:Color) -> StudioFloatingPanel {
        let edge = RoundedRectangle(cornerRadius:6).strokeBorder(color,lineWidth:2)
            .shadow(color:.black.opacity(0.38),radius:1)
        return .init(frame:frame.insetBy(dx:-3,dy:-3),content:edge,ignores:true)
    }
    func remove() {
        orderOut(nil);keys = nil;contentView = nil;close()
    }
}

/// Before sending an automatic scroll, verify the target still owns the
/// selection. No synthetic input goes to an arbitrary frontmost application.
struct StudioScrollTarget {
    let number:CGWindowID
    let pid:pid_t
    let window:CGRect
    let area:CGRect

    init?(_ choice:StudioSelection,top:CGFloat) {
        guard let app = choice.owner,app.pid > 0,app.pid != getpid(),app.id > 0 else { return nil }
        let offset = CGPoint(x:choice.display.frame.minX,y:top-choice.display.frame.maxY)
        window = app.frame.offsetBy(dx:offset.x,dy:offset.y)
        area = choice.area.offsetBy(dx:offset.x,dy:offset.y)
        guard window.insetBy(dx:-1,dy:-1).contains(area) else { return nil }
        number = app.id;pid = app.pid
    }

    func matches(_ windows:[FrozenScreen.Window]) -> Bool {
        let rect = area.insetBy(dx:2,dy:2)
        for candidate in windows where candidate.frame.intersects(rect) {
            if candidate.id == number {
                return pid == candidate.pid && candidate.frame.insetBy(dx:-1,dy:-1).contains(window)
                    && candidate.frame.insetBy(dx:-1,dy:-1).contains(area)
            }
            // A second window may cover the requested document, including
            // menus and popovers opened by the same application.
            return false
        }
        return false
    }

    func current() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],
                                                     kCGNullWindowID) as? [[String:Any]] else { return false }
        return matches(ScreenShooter.windowList(list))
    }

    func advance() -> Bool {
        guard AXIsProcessTrusted(),current(),let source = CGEventSource(stateID:.combinedSessionState),
              let event = CGEvent(scrollWheelEvent2Source:source,units:.pixel,wheelCount:1,
                                  wheel1:-Int32(clamping:Int(max(10,area.height*0.38))),wheel2:0,wheel3:0) else { return false }
        event.location = .init(x:area.midX,y:area.midY)
        event.postToPid(pid)
        return true
    }
}
