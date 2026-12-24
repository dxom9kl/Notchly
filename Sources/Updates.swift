import AppKit
import Combine
import Sparkle
import SwiftUI

@MainActor
final class AppUpdates: NSObject, ObservableObject, @preconcurrency SPUStandardUserDriverDelegate {
    static let shared = AppUpdates()
    private lazy var controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self)
    private var subscriptions = Set<AnyCancellable>()
    private var notice: NSPanel?
    private var hasStarted = false
    private var offers = UpdateOffers()
    private var dismissal: Task<Void, Never>?
    @Published private(set) var canCheck = false
    @Published private(set) var automatic = true
    @Published private(set) var available: String?

    var buttonTitle: String {
        if let available { return tr("Оновити до ", "Update to ") + available + "…" }
        return tr("Перевірити оновлення…", "Check for Updates…")
    }

    private var preview: Bool { Bundle.main.object(forInfoDictionaryKey: "NotchlyPreview") as? Bool == true }

    func start() {
        guard !preview else { automatic = false; return }
        guard !hasStarted else { return }
        hasStarted = true
        controller.startUpdater()
        let updater = controller.updater
        updater.publisher(for: \.canCheckForUpdates).removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.canCheck = $0 }.store(in: &subscriptions)
        updater.publisher(for: \.automaticallyChecksForUpdates).removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.automatic = $0 }.store(in: &subscriptions)
    }

    func setAutomatic(_ enabled: Bool) {
        guard !preview else { return }
        controller.updater.automaticallyChecksForUpdates = enabled
    }

    func check() {
        guard !preview else { return }
        hideNotice()
        // Sparkle would only say that it can't update a copy in this place.
        if Installation.current.isNeeded { return InstallerWindow.show() }
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    // A dockless app's scheduled Sparkle alert can be behind another window.
    // Leave the alert in Sparkle's hands and offer a temporary, nonactivating shortcut.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !state.userInitiated,!preview else { return }
        available = update.displayVersionString
        guard offers.shouldNotify(build:update.versionString,manual:state.userInitiated,preview:preview) else { return }
        showNotice(update.displayVersionString)
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        hideNotice()
    }

    func standardUserDriverWillFinishUpdateSession() {
        available = nil
        hideNotice()
    }

    private func showNotice(_ version: String) {
        hideNotice()
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        let bounds = screen.visibleFrame
        let rect = NSRect(x: bounds.maxX - 354, y: bounds.maxY - 88, width: 338, height: 74)
        let panel = NSPanel(contentRect: rect, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingView(rootView: UpdateNotice(version: version, show: { [weak self] in self?.check() },
                                                        dismiss: { [weak self] in self?.hideNotice() }))
        host.sizingOptions = []
        panel.contentView = host
        notice = panel
        panel.orderFrontRegardless()
        dismissal = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            self?.hideNotice()
        }
    }

    private func hideNotice() {
        dismissal?.cancel()
        dismissal = nil
        notice?.orderOut(nil)
        notice = nil
    }
}

private struct UpdateNotice: View {
    let version: String
    let show: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            NotchlyMark(side: 39).frame(width: 43, height: 43)
            VStack(alignment: .leading, spacing: 4) {
                Text("Notchly \(version)").font(.system(size: 14, weight: .semibold))
                Text(tr("Доступне оновлення", "Update available")).foregroundStyle(.secondary).font(.system(size: 12))
            }.lineLimit(1)
            Spacer(minLength: 0)
            Button(action: show) {
                Text(tr("Оновити…", "Update…")).font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 11).frame(height: 28).foregroundStyle(.black)
                    .background(obLilac, in: Capsule())
            }.buttonStyle(SoftAction())
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).frame(width: 20, height: 28)
            }.buttonStyle(.plain).help(tr("Закрити", "Dismiss"))
        }
        .padding(.horizontal, 13).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.09), in: .rect(cornerRadius: 18))
        .foregroundStyle(.white).preferredColorScheme(.dark)
    }
}
