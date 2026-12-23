import Foundation

/// A session of Claude Code, as Notchly's plugin in Claude writes it down: where it runs, what it does and which app shows it.
/// The prompts, the answers and the code stay in Claude.
struct ClaudeSession: Equatable, Identifiable {
    enum State: String { case working, waiting, done, failed, idle }
    /// What a waiting session needs from the person.
    enum Need: Equatable { case permission, answer, other }

    let id: String
    /// The folder of the project.
    let folder: String
    var state: State
    var need: Need?
    /// How long the last turn took, in seconds.
    var took: Int?
    /// The bundle identifier of the app that shows the session.
    var app: String?
    /// When the session began to do what it does now.
    var since: Date
    /// When the session last said that it is there.
    var seen: Date

    /// A session says every minute that it is there. A closed terminal says nothing.
    static let silence: TimeInterval = 180

    var project: String { URL(fileURLWithPath: folder).lastPathComponent }
    var isBusy: Bool { state == .working || state == .waiting }
    func isAlive(at now: Date) -> Bool { now.timeIntervalSince(seen) < Self.silence }

    static func read(_ data: Data) -> ClaudeSession? {
        guard data.count < 16_384, let note = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = note["id"] as? String, isName(id), let folder = note["folder"] as? String, folder.hasPrefix("/"),
              let state = (note["state"] as? String).flatMap(State.init), let since = date(note["since"]), let seen = date(note["seen"]) else { return nil }
        var need: Need?
        if state == .waiting {
            switch note["waiting_for"] as? String {
            case "permission prompt": need = .permission
            case "input needed": need = .answer
            default: need = .other
            }
        }
        let took = (note["took"] as? NSNumber).map(\.intValue).flatMap { $0 >= 0 ? $0 : nil }
        return ClaudeSession(id: id, folder: folder, state: state, need: need, took: state == .done ? took : nil,
                             app: app(bundle: note["app"] as? String, terminal: note["terminal"] as? String), since: since, seen: seen)
    }

    /// The app that started Claude, or else the one that the terminal names. Only a well-formed identifier can come out.
    static func app(bundle: String?, terminal: String?) -> String? {
        if let bundle, bundle.contains("."), bundle.count <= 255,
           bundle.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "." || $0 == "-" }) { return bundle }
        switch terminal {
        case "Apple_Terminal": return "com.apple.Terminal"
        case "iTerm.app": return "com.googlecode.iterm2"
        case "ghostty": return "com.mitchellh.ghostty"
        case "WarpTerminal": return "dev.warp.Warp-Stable"
        case "WezTerm": return "com.github.wez.wezterm"
        case "vscode": return "com.microsoft.VSCode"
        case "zed": return "dev.zed.Zed"
        default: return nil
        }
    }

    private static func isName(_ text: String) -> Bool {
        (1...128).contains(text.count) && text.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-" || $0 == "_" }
    }
    private static func date(_ value: Any?) -> Date? {
        guard let seconds = (value as? NSNumber)?.doubleValue, seconds.isFinite, seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}

/// The folder where the plugin writes the sessions down. Notchly makes it while the notch shows them, and without it the plugin writes nothing.
struct SessionFolder {
    var url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Notchly/claude-sessions", isDirectory: true)
    /// Files of sessions that ended without a word wait this long, because a Mac that wakes up needs a minute to hear from them.
    static let leftover: TimeInterval = 600

    func open() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    func close() { try? FileManager.default.removeItem(at: url) }

    /// The sessions that are there, the busy ones first and then the latest change.
    func sessions(at now: Date) -> [ClaudeSession] {
        let files = FileManager.default
        guard let names = try? files.contentsOfDirectory(at: url, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else { return [] }
        var found: [ClaudeSession] = []
        for file in names {
            let changed = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
            let session = file.pathExtension == "json" ? (try? Data(contentsOf: file)).flatMap(ClaudeSession.read) : nil
            if let session, session.isAlive(at: now) { found.append(session); continue }
            // Half a file is renamed in a moment. Whatever stays longer has nobody to finish it.
            if now.timeIntervalSince(max(changed, session?.seen ?? changed)) > Self.leftover { try? files.removeItem(at: file) }
        }
        return found.sorted { ($0.isBusy ? 1 : 0, $0.since) > ($1.isBusy ? 1 : 0, $1.since) }
    }
}

/// Says once that a session waits for the person, and once that it is done or has failed.
struct SessionReminder {
    private struct Memory: Equatable { let state: ClaudeSession.State, since: Date }
    private var known: [String: (memory: Memory, seen: Date)] = [:]
    private var looked = false

    /// The first look stays silent: whoever starts Notchly knows about the sessions already. Waiting comes first.
    mutating func news(_ sessions: [ClaudeSession], at now: Date) -> [ClaudeSession] {
        var news: [ClaudeSession] = []
        for session in sessions {
            let memory = Memory(state: session.state, since: session.since)
            if looked, known[session.id]?.memory != memory, [.waiting, .done, .failed].contains(session.state) { news.append(session) }
            known[session.id] = (memory, now)
        }
        // A session that comes back after a sleep of the Mac is no news. One that is gone for a day is forgotten.
        known = known.filter { now.timeIntervalSince($0.value.seen) < 86_400 }
        looked = true
        return news.filter { $0.state == .waiting } + news.filter { $0.state != .waiting }
    }
}

// MARK: - Words

extension ClaudeSession {
    /// What the session wants or has done, in a few words.
    var note: String {
        switch state {
        case .waiting:
            switch need {
            case .permission: return tr("Чекає на твій дозвіл", "Needs your permission")
            case .answer: return tr("Чекає на твою відповідь", "Waits for your answer")
            default: return tr("Чекає на тебе", "Waits for you")
            }
        case .done: return took.map { tr("Готово · ", "Done · ") + Self.length($0) } ?? tr("Готово", "Done")
        case .failed: return tr("Зупинка через помилку", "Stopped by an error")
        case .working: return tr("Працює", "Working")
        case .idle: return tr("Чекає на завдання", "Ready for a task")
        }
    }

    static func length(_ seconds: Int) -> String {
        let hours = seconds / 3600, minutes = seconds % 3600 / 60, rest = seconds % 60
        if hours > 0 { return tr("\(hours) год \(minutes) хв", "\(hours) h \(minutes) min") }
        return minutes > 0 ? tr("\(minutes) хв \(rest) с", "\(minutes) min \(rest) s") : tr("\(rest) с", "\(rest) s")
    }
}
