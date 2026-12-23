import AppKit

/// The sessions of Claude Code for the notch: which of them work, which wait for the user and which are done.
/// Notchly's plugin in Claude writes them into a folder, and this class watches it.
@MainActor
final class Sessions: ObservableObject {
    /// The busy ones first, then the latest change.
    @Published private(set) var list: [ClaudeSession] = []
    var announce: (ClaudeSession) -> Void = { _ in }
    var enabled = false { didSet { if enabled != oldValue { restart() } } }

    var waiting: ClaudeSession? { list.first { $0.state == .waiting } }
    var working: [ClaudeSession] { list.filter { $0.state == .working } }

    private let folder: SessionFolder
    /// The app in front. Whoever looks at a session already needs no card about it.
    private let front: () -> String?
    private var watcher: DispatchSourceFileSystemObject?
    private var loop: Task<Void, Never>?
    private var pending: DispatchWorkItem?
    private var reminder = SessionReminder()

    init(folder: SessionFolder = SessionFolder(), front: @escaping () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }) {
        self.folder = folder
        self.front = front
    }

    /// The plugin writes only while the folder is there, so it goes away together with the switch.
    private func restart() {
        watcher?.cancel()
        watcher = nil
        loop?.cancel()
        loop = nil
        guard enabled else {
            folder.close()
            list = []
            reminder = SessionReminder()
            return
        }
        guard (try? folder.open()) != nil else { return }
        // An update of Notchly can bring a plugin that tells more.
        if ClaudeLink().connected { try? ClaudeLink().refresh() }
        let handle = open(folder.url.path, O_EVTONLY)
        if handle >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: handle, eventMask: [.write, .rename, .delete], queue: .main)
            source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.soon() } }
            source.setCancelHandler { close(handle) }
            source.resume()
            watcher = source
        }
        // Sessions that end without a word are gone after three minutes of silence.
        loop = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(for: .seconds(30), tolerance: .seconds(5))
            }
        }
    }

    /// A file arrives in two steps. The folder is read once both are done.
    private func soon() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    func refresh(at now: Date = Date()) {
        guard enabled else { return }
        let found = folder.sessions(at: now)
        if found != list { list = found }
        let looking = front()
        for (place, session) in reminder.news(found, at: now).filter({ $0.app == nil || $0.app != looking }).enumerated() {
            if place == 0 { announce(session); continue }
            // Two sessions can change at the same time. The cards come one after another.
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(place) * 6) { [weak self] in self?.announce(session) }
        }
    }

    /// Brings forward the app that shows the session. Only an app that runs already: the file can't start anything.
    @discardableResult func bringForward(_ session: ClaudeSession) -> Bool {
        guard let app = session.app, let running = NSRunningApplication.runningApplications(withBundleIdentifier: app).first,
              let url = running.bundleURL else { return false }
        let setup = NSWorkspace.OpenConfiguration()
        setup.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: setup)
        return true
    }

    /// The name of the app that shows the session, as the Finder shows it.
    static func appName(_ session: ClaudeSession) -> String? {
        guard let app = session.app, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}
