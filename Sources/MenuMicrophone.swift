import AppKit
import ApplicationServices

/// Part of the drawer, so the microphone and the arrow cannot overflow separately.
enum MenuMicrophone {
    static let identifier = "Notchly.MenuBar.Microphone"
    static var title: String { tr("Мікрофон використовується", "Microphone in use") }

    /// One steady dot, distinct from both the arrow and the three-dot drawer style.
    static func draw(x: CGFloat) {
        let cx = x + MenuBarLayout.microphoneWidth / 2
        let dark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let color = dark ? NSColor(srgbRed: 0.42, green: 0.86, blue: 1, alpha: 1)
                         : NSColor(srgbRed: 0, green: 0.41, blue: 0.70, alpha: 1)
        color.setFill()
        NSBezierPath(ovalIn: CGRect(x: cx - 3.5, y: 7.5, width: 7, height: 7)).fill()
    }

    /// The drawer can itself be in overflow. Keep a separate, visible indicator
    /// below each menu bar during the one bounded attempt to make room for it.
    @MainActor final class Notice {
        private var panels = [NSPanel]()

        init() {
            let title = MenuMicrophone.title
            let label = NSAttributedString(string: title, attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white
            ])
            let size = NSSize(width: ceil(label.size().width) + 49, height: 34)
            let icon = NSImage(size: size, flipped: false) { rect in
                NSColor(srgbRed: 0.065, green: 0.067, blue: 0.08, alpha: 1).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 18, yRadius: 18).fill()
                NSGraphicsContext.saveGraphicsState()
                let transform = NSAffineTransform()
                transform.translateX(by: 12, yBy: 6)
                transform.concat()
                MenuMicrophone.draw(x: 0)
                NSGraphicsContext.restoreGraphicsState()
                label.draw(at: NSPoint(x: 30, y: floor((rect.height - label.size().height) / 2)))
                return true
            }
            for screen in NSScreen.screens {
                let margin = max(screen.safeAreaInsets.top, NSStatusBar.system.thickness) + 7
                let rect = NSRect(x: floor(screen.frame.midX - size.width / 2),
                                  y: screen.frame.maxY - margin - size.height, width: size.width, height: size.height)
                let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
                panel.appearance = NSAppearance(named: .darkAqua)
                panel.isOpaque = false
                panel.backgroundColor = .clear
                panel.hasShadow = true
                panel.hidesOnDeactivate = false
                panel.ignoresMouseEvents = true
                panel.level = .init(rawValue: NSWindow.Level.statusBar.rawValue + 1)
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
                let view = NSImageView(image: icon)
                view.setAccessibilityLabel(title)
                panel.contentView = view
                panel.orderFrontRegardless()
                panel.displayIfNeeded()
                panels.append(panel)
            }
        }

        var visible: Bool {
            !panels.isEmpty && panels.count == NSScreen.screens.count &&
            NSScreen.screens.allSatisfy { screen in
                panels.contains { screen.frame.contains($0.frame) && $0.isVisible && $0.isOnActiveSpace &&
                    $0.occlusionState.contains(.visible) }
            }
        }

        func close() {
            for panel in panels { panel.orderOut(nil) }
            panels.removeAll()
        }
    }

    struct Position: Equatable {
        let bars: [CGRect]
        let button: CGRect
        let width, center: CGFloat

        /// Frames can survive overflow. Require room for both the dot and the drawer,
        /// then confirm the actual hit at the dot on each display.
        func visible(frames: [CGRect], hit: (CGPoint) -> Bool) -> Bool {
            let targetWidth = MenuBarLayout.microphoneWidth + MenuBarLayout.button
            let offset = center - MenuBarLayout.microphoneWidth / 2
            guard !bars.isEmpty, offset >= 0, offset + targetWidth <= width else { return false }
            return bars.allSatisfy { bar in
                frames.contains { frame in
                    guard frame.width >= width, frame.height >= 18 else { return false }
                    let point = CGPoint(x: frame.midX - width / 2 + center, y: frame.midY)
                    let drawer = CGRect(x: point.x - MenuBarLayout.microphoneWidth / 2,
                                        y: point.y - 9, width: targetWidth, height: 18)
                    return bar.contains(drawer) && hit(point)
                }
            }
        }
    }

    /// Only read the owner and identity of our own item. No screenshot or mouse event.
    /// Run off the main thread because the remote hit test can call back into AppKit.
    static func isVisible(_ position: Position, remoteFrames: () -> [CGRect]) -> Bool {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.2)
        func hit(_ point: CGPoint) -> Bool {
            var element: AXUIElement?
            guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &element) == .success,
                  let element else { return false }
            var item = element
            for depth in 0...1 {
                var pid: pid_t = 0
                guard AXUIElementGetPid(item, &pid) == .success, pid == getpid() else { return false }
                var value: CFTypeRef?
                if AXUIElementCopyAttributeValue(item, kAXIdentifierAttribute as CFString, &value) == .success,
                   value as? String == identifier { return true }
                // Some hosts substitute the item's autosave name for its AX identifier.
                if AXUIElementCopyAttributeValue(item, kAXDescriptionAttribute as CFString, &value) == .success,
                   let label = value as? String, label.hasPrefix(title + ",") { return true }
                // Some versions expose the image inside the button.
                guard depth == 0, AXUIElementCopyAttributeValue(item, kAXParentAttribute as CFString, &value) == .success,
                      let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return false }
                item = value as! AXUIElement
            }
            return false
        }
        if position.visible(frames: [position.button], hit: hit) { return true }
        return position.visible(frames: remoteFrames(), hit: hit)
    }
}
