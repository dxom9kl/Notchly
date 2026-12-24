import AppKit
import ApplicationServices
import SwiftUI

/// What people allow in System Settings.
enum Access {
    case accessibility, screen

    fileprivate var anchor: String { self == .screen ? "Privacy_ScreenCapture" : "Privacy_Accessibility" }
    fileprivate var symbol: String { self == .screen ? "camera.viewfinder" : "accessibility" }
    fileprivate var title: String { self == .screen ? tr("Запис екрана", "Screen Recording") : tr("Універсальний доступ", "Accessibility") }
    var granted: Bool { self == .screen ? CGPreflightScreenCaptureAccess() : AXIsProcessTrusted() }
}

/// A separate nonactivating panel stays draggable when System Settings is in front.
@MainActor
final class AccessibilityGuide {
    private var panel: NSPanel?
    private var watching: Task<Void, Never>?
    private var onGrant: (() -> Void)?
    private var access = Access.accessibility

    func show(_ app: AccessibilityApp, for access: Access = .accessibility, onGrant: @escaping () -> Void) {
        dismiss()
        self.onGrant = onGrant
        self.access = access
        let guide = AccessCard(app: app, access: access, open: { Self.openSettings(access) },
                               check: { [weak self] in self?.check() ?? false },
                               close: { [weak self] in self?.dismiss() })
        let host = NSHostingView(rootView: guide)
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: host.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Notchly · " + access.title
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = host
        self.panel = panel
        Self.openSettings(access)
        watching = Task { [weak self, weak panel] in
            // Wait briefly for Settings to finish opening before positioning the card.
            for attempt in 0...6 {
                if attempt > 0 {
                    do { try await Task.sleep(for: .milliseconds(130)) } catch { return }
                }
                guard !Task.isCancelled, let panel else { return }
                let frame = Self.settingsFrame()
                guard frame != nil || attempt == 6 else { continue }
                Self.place(panel, beside: frame)
                panel.orderFrontRegardless()
                break
            }
            for _ in 0..<300 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, !Task.isCancelled, !check() else { return }
            }
            self?.dismiss()
        }
    }

    private static func openSettings(_ access: Access) {
        NotificationCenter.default.post(name:InputSafety.willOpenSettings,object:nil)
        for page in ["com.apple.settings.PrivacySecurity.extension", "com.apple.preference.security"] {
            if let url = URL(string: "x-apple.systempreferences:\(page)?\(access.anchor)"),
               NSWorkspace.shared.open(url) { return }
        }
        if access == .screen { _ = CGRequestScreenCaptureAccess(); return }
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    private func check() -> Bool {
        guard access.granted else { return false }
        let granted = onGrant
        dismiss()
        granted?()
        return true
    }

    func dismiss() {
        watching?.cancel()
        watching = nil
        onGrant = nil
        panel?.orderOut(nil)
        panel = nil
    }

    private static func settingsFrame() -> CGRect? {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences")
            .first?.processIdentifier, let top = NSScreen.screens.first?.frame.maxY,
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                     kCGNullWindowID) as? [[String: Any]] else { return nil }
        for window in windows {
            guard window[kCGWindowOwnerPID as String] as? pid_t == pid,
                  window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  var frame = CGRect(dictionaryRepresentation: bounds), frame.width > 450, frame.height > 300 else { continue }
            frame.origin.y = top - frame.maxY
            return frame
        }
        return nil
    }

    private static func place(_ panel: NSPanel, beside frame: CGRect?) {
        let screen = frame.flatMap { window in
            NSScreen.screens.first { $0.frame.contains(CGPoint(x: window.midX, y: window.midY)) }
        } ?? NSScreen.main
        guard let screen else { return }
        panel.setFrameOrigin(AccessibilityApp.origin(size: panel.frame.size, screen: screen.visibleFrame, settings: frame))
    }
}

private struct AccessCard: View {
    let app: AccessibilityApp
    let access: Access
    let open: () -> Void
    let check: () -> Bool
    let close: () -> Void
    @State private var checked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 8) {
                Image(systemName: access.symbol).foregroundStyle(settingsAccent).font(.system(size: 19))
                Text(access.title).font(.system(size: 16, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(.secondary)
                }.buttonStyle(.plain).accessibilityLabel(tr("Закрити", "Close"))
            }
            if access == .screen {
                step(1, tr("Увімкни перемикач біля Notchly. Якщо її немає в списку, перетягни її туди.",
                           "Turn on the switch beside Notchly. If it isn’t on the list, drag it there."))
                step(2, tr("Погодься на перезапуск Notchly, коли macOS його запропонує.",
                           "Agree to restart Notchly when macOS offers it."))
            } else {
                step(1, tr("Якщо бачиш старий запис «\(app.previousName)», вибери його й натисни «−». Це вилучить лише дозвіл.",
                           "If you see an old “\(app.previousName)” entry, select it and click −. This removes only its permission.", "Если в списке осталась старая запись «\(app.previousName)», выделите её и нажмите «−». Удалится только разрешение."))
                step(2, tr("Перетягни цю програму в список і ввімкни перемикач біля неї.",
                           "Drag this app into the list, then turn on its switch."))
            }
            AccessAppTile(app: app)
            HStack {
                Button(action: open) {
                    Label(tr("Налаштування", "Open Settings"), systemImage: "gearshape")
                }
                Spacer()
                Button { checked = !check() } label: {
                    Label(tr("Перевірити", "Check again"), systemImage: "arrow.clockwise")
                }
            }.controlSize(.regular)
            if checked {
                Text(tr("macOS ще не надала доступ цій копії.", "macOS hasn’t granted this copy access yet."))
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16).frame(width: 336)
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.primary.opacity(0.13), lineWidth: 0.75))
        .tint(settingsAccent)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Text(verbatim: String(number)).font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(settingsAccent).frame(width: 20, height: 20)
                .background(settingsAccent.opacity(0.14), in: Circle())
            Text(verbatim: text).font(.system(size: 13)).lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct AccessAppTile: View {
    let app: AccessibilityApp
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().interpolation(.high)
                .frame(width: 46, height: 46).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: app.name).font(.system(size: 13.5, weight: .semibold))
                Text(verbatim: app.url.deletingLastPathComponent().path).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }.lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Image(systemName: "hand.draw.fill").font(.system(size: 19)).foregroundStyle(settingsAccent)
                .accessibilityHidden(true).padding(.trailing, 4)
        }
        .padding(9)
        .background(settingsAccent.opacity(hovered ? 0.17 : 0.08), in: .rect(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(settingsAccent.opacity(hovered ? 0.95 : 0.5),
                                                                 style: .init(lineWidth: 1.2, dash: [5, 3])))
        .overlay(DragHandle(app: app))
        .onHover { hovered = $0 }
        .help(app.url.path)
        .accessibilityElement(children: .combine)
        .accessibilityHint(tr("Перетягни у список універсального доступу.", "Drag into the Accessibility list."))
        .accessibilityAction(named: tr("Показати у Finder", "Show in Finder")) {
            NSWorkspace.shared.activateFileViewerSelecting([app.url])
        }
    }

    private struct DragHandle: NSViewRepresentable {
        let app: AccessibilityApp
        func makeNSView(context: Context) -> AccessibilityDragView { AccessibilityDragView() }
        func updateNSView(_ view: AccessibilityDragView, context: Context) { view.app = app }
    }
}
