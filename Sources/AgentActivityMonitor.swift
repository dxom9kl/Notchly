import Combine
import CoreServices
import Foundation

/// Only the envelope of a log entry. No prompt, reply, command or tool result is decoded.
private struct ActivityLine: Decodable {
    struct Payload: Decodable {
        let type: String
        let turn_id: String?
        let error: Failure?
        struct Failure: Decodable {
            // The presence of a non-null error is enough, whatever its shape.
            init(from decoder: Decoder) {}
        }
    }
    struct Message: Decodable { let stop_reason: String? }
    struct Limits: Decodable { let status: String? }
    let type, timestamp: String
    let payload: Payload?
    let message: Message?
    let subtype: String?
    let isSidechain, isMeta, isApiErrorMessage, is_error: Bool?
    let quotaLimits: Limits?

    enum State { case busy, done, stopped }
    var codex: State? {
        guard let payload else { return nil }
        if type == "response_item" {
            switch payload.type {
            case "function_call", "function_call_output", "custom_tool_call", "custom_tool_call_output", "reasoning": return .busy
            default: return nil
            }
        }
        guard type == "event_msg" else { return nil }
        switch payload.type {
        case "task_started", "turn_started", "exec_command_begin", "exec_command_end", "agent_reasoning": return .busy
        case "task_complete", "turn_complete": return payload.error == nil ? .done : .stopped
        case "turn_aborted", "task_aborted", "error", "shutdown_complete": return .stopped
        default: return nil
        }
    }
    var claude: State? {
        guard isSidechain != true, isMeta != true else { return nil }
        if isApiErrorMessage == true || is_error == true || quotaLimits?.status == "rejected" { return .stopped }
        switch type {
        case "user": return .busy
        case "assistant":
            guard let message else { return nil }
            switch message.stop_reason {
            case "end_turn", "stop_sequence": return .done
            case "tool_use", "pause_turn", nil: return .busy
            default: return .stopped
            }
        case "result": return subtype == "success" ? .done : .stopped
        default: return nil
        }
    }

    struct Event {
        let state: State
        let time: Date
        let id: String?
        var sawStart = false
    }

    static func latest(in file: URL, agent: Agent, since: Date?) -> Event? {
        var ended = false
        var terminal: Event?
        let decoder = JSONDecoder()
        let event: Event? = LogTail.last(of: file, with: "\"type\"", reach: 256 << 10, piece: 16 << 10) { data in
            guard let line = try? decoder.decode(ActivityLine.self, from: data) else { return nil }
            // A duration can follow the real stop reason in the same write, including on cancellation.
            if agent == .claude && line.type == "system" && line.subtype == "turn_duration" {
                ended = true
                return nil
            }
            guard let state = agent == .codex ? line.codex : line.claude,
                  let time = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(line.timestamp)) ??
                    (try? Date.ISO8601FormatStyle().parse(line.timestamp)) else { return nil }
            let id = line.payload?.turn_id
            // Very short tasks can start and finish in a single filesystem notification.
            // Look back only as far as the previous turn boundary, never before monitoring began.
            if var finish = terminal, let since {
                finish.sawStart = state == .busy && !ended && time > since && time <= finish.time
                    && (id == nil || finish.id == nil || id == finish.id)
                return finish
            }
            let latest = Event(state: ended && state == .busy ? .stopped : state, time: time, id: id)
            if state == .done, let since, time > since {
                terminal = latest
                ended = false
                return nil
            }
            return latest
        }
        return event ?? terminal
    }
}

/// All disk access and state changes run on one utility queue.
struct AgentActivityScan {
    struct Update {
        var codex = 0, claude = 0
        var finished: [Agent] = []
        var expires: Date?
    }
    private struct Turn {
        let agent: Agent
        let time: Date
        let id: String?
    }
    private struct Probe: Decodable {
        let sessionId, status: String
    }
    private let codexRoot, claudeRoot, statusRoot: URL
    let roots: [URL]
    private var running: [URL: Turn] = [:]
    private var began = Date.distantFuture
    private var finishedAt: [URL: Date] = [:]
    private var statuses: [URL: (probe: Probe, time: Date)] = [:]
    // Covers a quiet spell during a long tool call, but not a crashed session forever.
    static let timeout: TimeInterval = 180

    init(home: URL, codex: Bool, claude: Bool) {
        // Both the file enumerator and FSEvents return physical paths, even for
        // a symlinked home or session directory. Keep all keys in that form.
        func physical(_ url: URL) -> URL {
            guard let path = try? url.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath else { return url }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        let home = physical(home)
        codexRoot = physical(home.appendingPathComponent(".codex/sessions", isDirectory: true))
        claudeRoot = physical(home.appendingPathComponent(".claude/projects", isDirectory: true))
        statusRoot = physical(home.appendingPathComponent(".claude/sessions", isDirectory: true))
        roots = (codex ? [codexRoot] : []) + (claude ? [claudeRoot, statusRoot] : [])
    }

    /// Scan on startup or if filesystem events are lost. Open only recent files.
    private func recent(since: Date) -> [URL] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey, .isDirectoryKey]
        var files: [(file: URL, time: Date)] = []
        for root in roots {
            guard let paths = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else { continue }
            for case let file as URL in paths {
                guard let info = try? file.resourceValues(forKeys: keys) else { continue }
                if info.isDirectory == true {
                    if root == statusRoot || (root == claudeRoot && paths.level > 1) { paths.skipDescendants() }
                    continue
                }
                guard file.pathExtension == (root == statusRoot ? "json" : "jsonl"), info.isRegularFile == true,
                      let time = info.contentModificationDate, time > since else { continue }
                files.append((file, time))
            }
        }
        return files.sorted { $0.time > $1.time }.prefix(128).map(\.file)
    }

    /// Used only when macOS could not start a file event stream.
    fileprivate func rescanPaths() -> [URL] {
        recent(since: Date() - Self.timeout) + Array(running.keys) + Array(statuses.keys)
    }

    /// A nil list is a new baseline. An empty one only expires sessions without reading the disk.
    mutating func update(files: [URL]?, now: Date = Date()) -> Update {
        let cutoff = now - Self.timeout
        var result = Update()
        if files == nil {
            running.removeAll()
            statuses.removeAll()
            began = now
            finishedAt.removeAll()
        }
        finishedAt = finishedAt.filter { $0.value > cutoff }
        running = running.filter { $0.value.time > cutoff }
        statuses = statuses.filter { $0.value.time > cutoff }
        let changed = Set(files ?? recent(since: cutoff))
        for var file in changed {
            guard let root = roots.first(where: { file.path.hasPrefix($0.path + "/") }),
                  file.pathExtension == (root == statusRoot ? "json" : "jsonl") else { continue }
            if files != nil { file.removeAllCachedResourceValues() }
            guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]),
                  info.isRegularFile == true, let modified = info.contentModificationDate, modified > cutoff else {
                running[file] = nil
                // Closing Claude removes its probe. Don't revive an old transcript left mid-turn.
                if let removed = statuses.removeValue(forKey: file) {
                    running = running.filter { path, turn in
                        turn.agent != .claude || changed.contains(path) || path.deletingPathExtension().lastPathComponent != removed.probe.sessionId
                    }
                }
                continue
            }
            if root == statusRoot {
                // Recent Claude Code versions explicitly distinguish working from waiting for input.
                guard let pid = Int32(file.deletingPathExtension().lastPathComponent), pid > 0, getpgid(pid) >= 0,
                      let size = info.fileSize, size <= 64 << 10, let data = try? Data(contentsOf: file),
                      let probe = try? JSONDecoder().decode(Probe.self, from: data) else { statuses[file] = nil; continue }
                statuses[file] = (probe, min(modified, now))
                continue
            }
            let agent: Agent = root == codexRoot ? .codex : .claude
            // Claude also keeps nested transcripts for tools and subagents of the same conversation.
            if agent == .claude && file.pathComponents.count != root.pathComponents.count + 2 { continue }
            let old = running[file]
            let since = old == nil && files != nil ? max(began, finishedAt[file] ?? cutoff) : nil
            guard let event = ActivityLine.latest(in: file, agent: agent, since: since),
                  event.time > cutoff, event.time <= now + 5 else { continue }
            let (state, time, id) = (event.state, event.time, event.id)
            if let old, time < old.time { continue }
            if state == .busy {
                running[file] = Turn(agent: agent, time: time, id: id ?? old?.id)
            } else {
                if let old, let was = old.id, let id, was != id { continue }
                running[file] = nil
                // Reopening the app, expiring, cancellation and a repeated notification aren't finishes.
                finishedAt[file] = time
                if state == .done && (old != nil || event.sawStart) { result.finished.append(agent) }
            }
        }
        var claude = Set<String>()
        for (file, turn) in running {
            if turn.agent == .codex { result.codex += 1 }
            else { claude.insert(file.deletingPathExtension().lastPathComponent) }
        }
        for (probe, _) in statuses.values.sorted(by: { $0.time < $1.time }) {
            if probe.status == "busy" { claude.insert(probe.sessionId) }
            else { claude.remove(probe.sessionId) }
        }
        result.claude = claude.count
        let times = running.values.map(\.time) + statuses.values.map(\.time)
        result.expires = times.min().map { $0 + Self.timeout }
        return result
    }
}

/// Watch only the selected session directories. FSEvents coalesces bursts of writes to each log.
private final class AgentSessionWatcher {
    private let queue = DispatchQueue(label: "Notchly.AgentActivity", qos: .utility)
    private let timer: DispatchSourceTimer
    private var scan: AgentActivityScan
    private var stream: FSEventStreamRef?
    private var reported: (Int, Int)?
    var publish: ((AgentActivityScan.Update) -> Void)?

    init(scan: AgentActivityScan) {
        self.scan = scan
        timer = DispatchSource.makeTimerSource(queue: queue)
    }

    func start() {
        queue.async { [self] in
            var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: { pointer in
                if let pointer { _ = Unmanaged<AgentSessionWatcher>.fromOpaque(pointer).retain() }
                return pointer
            }, release: { pointer in
                if let pointer { Unmanaged<AgentSessionWatcher>.fromOpaque(pointer).release() }
            }, copyDescription: nil)
            let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
                guard let info else { return }
                let watcher = Unmanaged<AgentSessionWatcher>.fromOpaque(info).takeUnretainedValue()
                let names = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
                var changed: [URL] = []
                for i in 0..<count {
                    if flags[i] & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0 { watcher.refresh(nil); return }
                    changed.append(URL(fileURLWithPath: String(cString: names[i]), isDirectory: false))
                }
                watcher.refresh(changed)
            }
            let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents)
            stream = FSEventStreamCreate(nil, callback, &context, scan.roots.map(\.path) as CFArray,
                                         FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.35, flags)
            if let stream {
                FSEventStreamSetDispatchQueue(stream, queue)
                if !FSEventStreamStart(stream) {
                    FSEventStreamInvalidate(stream)
                    FSEventStreamRelease(stream)
                    self.stream = nil
                }
            }
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                self.refresh(self.stream == nil ? self.scan.rescanPaths() : [])
            }
            timer.resume()
            refresh(nil)
        }
    }

    private func refresh(_ files: [URL]?) {
        let update = scan.update(files: files)
        if stream == nil {
            timer.schedule(deadline: .now() + 15)
        } else if let expires = update.expires {
            timer.schedule(wallDeadline: .now() + max(0, expires.timeIntervalSinceNow))
        } else { timer.schedule(deadline: .distantFuture) }
        let counts = (update.codex, update.claude)
        if let reported, reported == counts, update.finished.isEmpty { return }
        reported = counts
        publish?(update)
    }

    func stop() {
        queue.async { [self] in
            timer.cancel()
            guard let stream else { return }
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }
}

@MainActor
final class AgentActivityMonitor: ObservableObject {
    static let shared = AgentActivityMonitor()
    @Published private(set) var codexCount = 0
    @Published private(set) var claudeCount = 0
    var onFinished: ((Agent) -> Void)?
    private var watcher: AgentSessionWatcher?
    private var enabled = (false, false)
    private let home: URL

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }
    deinit { watcher?.stop() }

    func configure(codex: Bool, claude: Bool) {
        guard enabled != (codex, claude) else { return }
        enabled = (codex, claude)
        watcher?.stop()
        watcher = nil
        if !codex { codexCount = 0 }
        if !claude { claudeCount = 0 }
        guard codex || claude else { return }
        let next = AgentSessionWatcher(scan: AgentActivityScan(home: home, codex: codex, claude: claude))
        watcher = next
        next.publish = { [weak self, weak next] update in
            DispatchQueue.main.async { [weak self, weak next] in
                guard let self, let next, self.watcher === next else { return }
                if self.codexCount != update.codex { self.codexCount = update.codex }
                if self.claudeCount != update.claude { self.claudeCount = update.claude }
                for agent in update.finished { self.onFinished?(agent) }
            }
        }
        next.start()
    }
}
