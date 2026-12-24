import AppKit
import SwiftUI

/// The window that puts Notchly into Applications with one click.
@MainActor
final class InstallerWindow: NSObject, NSWindowDelegate {
    private static var current: InstallerWindow?
    private let window: NSWindow
    private let installer = Installer()
    /// Opens Notchly where it is. A Notchly that is already running doesn't need this.
    private var skip: (() -> Void)?

    static func show(skip: (() -> Void)? = nil) {
        if current == nil { current = InstallerWindow(skip: skip) }
        bringForward()
    }

    static func bringForward() {
        guard let current else { return }
        NSApp.activate(ignoringOtherApps: true)
        current.window.makeKeyAndOrderFront(nil)
    }

    private init(skip: (() -> Void)?) {
        self.skip = skip
        window = NSWindow(contentRect: NSRect(origin: .zero, size: InstallerView.size),
                          styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.title = "Notchly"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        // Without an icon in the Dock nobody would find the window behind others again.
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.delegate = self
        let host = NSHostingView(rootView: InstallerView(installer: installer, skip: skip == nil ? nil : { [weak self] in self?.openHere() }))
        host.sizingOptions = []
        window.contentView = host
        window.center()
    }

    private func openHere() {
        let open = skip
        skip = nil
        window.close()
        open?()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { !installer.isBusy }

    func windowWillClose(_ notification: Notification) {
        Self.current = nil
        // Before Notchly has started, this window is all there is of it.
        if skip != nil { NSApp.terminate(nil) }
    }
}

/// The copy that was opened last is the one that works. macOS could refuse to open a second one, but then a new Notchly
/// on its disk image would only bring back the old one that is still running.
@MainActor
enum OtherCopies {
    /// A previous version may predate the Accessibility guide. Keep its file
    /// name for this launch only, and only if there was a single older copy.
    private(set) static var previousName: String?

    static func quit() async -> Bool {
        let mine = NSRunningApplication.current, opened = mine.launchDate ?? .now
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0 != mine && AppEntrance.older($0.launchDate ?? .distantPast,pid:$0.processIdentifier,
                                                       than:opened,owner:mine.processIdentifier) }
        previousName = others.count == 1 ? others.first?.bundleURL?.lastPathComponent : nil
        others.forEach { $0.terminate() }
        for _ in 0..<50 where !others.allSatisfy(\.isTerminated) { try? await Task.sleep(for: .milliseconds(100)) }
        // An editor can be saving a file or waiting for the user's decision.
        // A second launch must never kill the copy that owns those edits.
        if let running = others.first(where:{ !$0.isTerminated }) {
            running.activate(options:[])
            return false
        }
        return true
    }
}

@MainActor
final class Installer: ObservableObject {
    enum Stage { case ready, moving, done, failed }
    @Published private(set) var stage = Stage.ready
    var isBusy: Bool { stage == .moving || stage == .done }

    func install() {
        guard !isBusy else { return }
        stage = .moving
        Task {
            let start = ContinuousClock.now
            guard await OtherCopies.quit() else { stage = .failed;return }
            let copy = await Task.detached(priority: .userInitiated) { try? Installation.current.install() }.value
            // Copying takes less time than the jump of the hamster.
            try? await Task.sleep(until: start + .seconds(InstallerView.jump + 0.05), clock: .continuous)
            guard let copy else { return stage = .failed }
            stage = .done
            try? await Task.sleep(for: .seconds(1.4))
            do {
                try Installation.open(copy, after: getpid())
                NSApp.terminate(nil)
            } catch { stage = .failed }
        }
    }
}

struct InstallerView: View {
    static let size = CGSize(width: 480, height: 390)
    static let jump = 0.62
    @ObservedObject var installer: Installer
    let skip: (() -> Void)?
    @State private var language = AppLanguage.current
    @State private var flight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var calm

    private let middle: CGFloat = 136
    private let distance: CGFloat = 244

    var body: some View {
        let stage = installer.stage
        ZStack(alignment: .top) {
            Night(moon: CGPoint(x: 0.5, y: middle / Self.size.width), radius: 0.062, horizon: 0.49)
            notch(open: stage == .done)
            picture(Self.folder)
                .overlay(alignment: .bottomTrailing) {
                    if stage == .done {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 30, weight: .bold))
                            .symbolRenderingMode(.palette).foregroundStyle(.white, .green)
                            .transition(.scale(scale: 0.3).combined(with: .opacity))
                    }
                }
                .scaleEffect(stage == .done ? 1.09 : 1)
                .position(x: (Self.size.width + distance) / 2, y: middle)
            picture(Self.hamster)
                .modifier(Jump(progress: flight, distance: distance, height: calm ? 0 : 74))
                .position(x: (Self.size.width - distance) / 2, y: middle)
            words(stage)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        // A Notchly that is already running has its language and shows it in other windows too.
        .overlay(alignment: .topTrailing) { if !installer.isBusy, skip != nil { languageButton } }
        .animation(Motion.opening, value: stage)
        .onChange(of: stage) { _, stage in
            if stage == .moving {
                withAnimation(.timingCurve(0.45, 0, 0.7, 1, duration: Self.jump)) { flight = 1 }
            } else if stage == .failed {
                withAnimation(Motion.page) { flight = 0 }
            }
        }
        .foregroundStyle(.white).preferredColorScheme(.dark).ignoresSafeArea()
    }

    private func words(_ stage: Installer.Stage) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 7) {
                Text(title(stage)).font(.system(size: 25, weight: .bold, design: .rounded))
                Text(explanation(stage)).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.88))
                    .multilineTextAlignment(.center).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }.id(title(stage)).transition(.blurReplace)
            Spacer(minLength: 0)
            if !installer.isBusy {
                Button(action: installer.install) {
                    Text(stage == .failed ? tr("Спробувати ще раз", "Try Again") : tr("Встановити", "Install"))
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 30).frame(height: 36).background(obLilac, in: Capsule())
                }.buttonStyle(SoftAction()).keyboardShortcut(.defaultAction)
                if let skip {
                    Button(action: skip) {
                        Text(tr("Відкрити без встановлення", "Open Without Installing")).font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.75)).padding(.horizontal, 10).frame(height: 24)
                    }.buttonStyle(SoftAction()).padding(.top, 6)
                }
            }
        }
        .id(language)
        .padding(.top, 218).padding(.bottom, skip == nil ? 26 : 12).padding(.horizontal, 44)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
    }

    private func title(_ stage: Installer.Stage) -> String {
        switch stage {
        case .ready, .moving: tr("Встанови Notchly", "Install Notchly")
        case .done: tr("Готово!", "Done!")
        case .failed: tr("Не вийшло", "That didn’t work")
        }
    }

    private func explanation(_ stage: Installer.Stage) -> String {
        switch stage {
        case .ready, .moving: tr("Один клік, і хом’як житиме в «Програмах».\nЛише звідти Notchly може оновлюватися.",
                                 "One click and the hamster lives in Applications.\nNotchly can only update itself from there.")
        case .done: tr("Notchly зараз відкриється. Дивися на виріз екрана.", "Notchly opens in a moment. Watch the notch.")
        case .failed: tr("Перетягни Notchly в «Програми» у Finder\nі відкрий звідти.", "Drag Notchly into Applications in the Finder\nand open it from there.")
        }
    }

    /// The cutout of the window wakes up like the real one when the hamster has moved in.
    private func notch(open: Bool) -> some View {
        HStack {
            NotchlyMark(side: 19)
            Spacer()
            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.green)
        }
        .padding(.horizontal, 11).opacity(open ? 1 : 0)
        .frame(width: open ? 196 : 128, height: open ? 29 : 24)
        .background { NotchOutline().fill(.black) }
        .accessibilityHidden(true)
    }

    private var languageButton: some View {
        let other: AppLanguage = language == .uk ? .en : .uk
        return Button {
            AppLanguage.current = other
            language = other
        } label: {
            Label(other.name, systemImage: "globe").font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.8)).padding(.horizontal, 12).frame(height: 32)
        }.buttonStyle(SoftAction())
    }

    private func picture(_ image: NSImage) -> some View {
        Image(nsImage: image).resizable().interpolation(.high).frame(width: 104, height: 104).accessibilityHidden(true)
    }

    private static let hamster = icon(of: Bundle.main.bundleURL)
    private static let folder = icon(of: URL(fileURLWithPath: "/Applications"))

    private static func icon(of url: URL) -> NSImage {
        let image = NSWorkspace.shared.icon(forFile: url.path)
        image.size = NSSize(width: 128, height: 128)
        return image
    }
}

/// An arc from one place to another. The picture gets smaller and vanishes where it lands.
private struct Jump: ViewModifier, Animatable {
    var progress: CGFloat
    let distance: CGFloat
    let height: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.scaleEffect(1 - 0.7 * progress * progress)
            .rotationEffect(.degrees(height == 0 ? 0 : 16 * sin(Double.pi * Double(progress))))
            .offset(x: distance * progress, y: -4 * height * progress * (1 - progress))
            .opacity(progress < 0.86 ? 1 : (1 - progress) / 0.14)
    }
}
