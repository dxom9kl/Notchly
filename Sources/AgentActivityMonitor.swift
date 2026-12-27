import Combine
import CoreServices
import Foundation

/// Status needs only the envelope. Explicit question tools are handled separately.
private struct ActivityLine: Decodable {
    struct Payload: Decodable {
        let type: String?
        let turn_id: String?
        let will_retry: Bool?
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
            case "function_call", "function_call_output", "custom_tool_call", "custom_tool_call_output",
                 "web_search_call", "image_generation_call", "reasoning": return .busy
            default: return nil
            }
        }
        guard type == "event_msg" else { return nil }
        switch payload.type {
        case "task_started", "turn_started", "exec_command_begin", "exec_command_end",
             "agent_reasoning", "agent_message", "user_message", "item_started", "item_completed",
             "mcp_tool_call_begin", "mcp_tool_call_end", "web_search_begin", "web_search_end": return .busy
        case "task_complete", "turn_complete": return payload.error == nil ? .done : .stopped
        case "error": return payload.will_retry == true ? .busy : .stopped
        case "turn_aborted", "task_aborted", "shutdown_complete": return .stopped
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

    /// The turn that the new lines of a Codex file belong to. Answers and tools don't name it.
    static func turn(in file: URL, new bytes: Int) -> String? {
        LogTail.last(of: file, with: "\"turn_id\"", reach: min(max(0, bytes) + 1, 8 << 20), piece: 16 << 10) {
            try? JSONDecoder().decode(ActivityLine.self, from: $0).payload?.turn_id
        }
    }

    /// Esc leaves nothing but this note of Claude Code behind. It is compared as it is, and no message is decoded for it.
    private static let interruption = Data(#""[Request interrupted by user"#.utf8)

    static func latest(in file: URL, agent: Agent, since: Date?) -> Event? {
        var ended = false
        var terminal: Event?
        let decoder = JSONDecoder()
        func parse(_ data: Data) -> Event? {
            guard let line = try? decoder.decode(ActivityLine.self, from: data) else { return nil }
            // A duration can follow the real stop reason in the same write, including on cancellation.
            if agent == .claude && line.type == "system" && line.subtype == "turn_duration" {
                ended = true
                return nil
            }
            let interrupted = agent == .claude && line.type == "user" && data.range(of: interruption) != nil
            guard let state = agent == .codex ? line.codex : interrupted ? .stopped : line.claude,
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
        // Typical writes fit in a single 16 KiB read. A tool result or a
        // compaction envelope can be several MiB and obscure the last event.
        if let event = LogTail.last(of: file, with: "\"type\"", reach: 256 << 10, piece: 16 << 10, read: parse) {
            return event
        }
        guard let bytes = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              bytes > 256 << 10 else { return terminal }
        ended = false
        terminal = nil
        return LogTail.last(of: file, with: "\"type\"", reach: 8 << 20, piece: 512 << 10, read: parse) ?? terminal
    }
}

/// Display state never includes a transcript path or command. Only a validated
/// Codex thread UUID can become a link.
struct AgentLiveSession:Identifiable,Equatable {
    enum State:Equatable { case running,question,permission }
    let id:Int
    let agent:Agent
    let thread:UUID?
    var parent:Int?
    var updated:Date
    var state:State
    var origin:AgentOrigin?
    var claudeID:UUID?
    func matches(_ question:AgentQuestion) -> Bool {
        guard agent == question.agent, !question.session.isEmpty else { return false }
        let id = agent == .codex ? thread : claudeID
        return id != nil && id == UUID(uuidString:String(question.session.suffix(36)))
    }
    var threadURL:URL? {
        guard agent == .codex,let thread else { return nil }
        return URL(string:"codex://threads/" + thread.uuidString.lowercased())
    }
}

/// All disk access and state changes run on one utility queue.
struct AgentActivityScan {
    struct Update {
        var codex = 0, claude = 0
        var finished: [Agent] = []
        var expires: Date?
        var questions: [AgentQuestion] = []
        var sessions:[AgentLiveSession] = []
        var initial = false

        func matches(_ other: Self) -> Bool {
            codex == other.codex && claude == other.claude && questions == other.questions && sessions == other.sessions
        }
    }
    private struct SessionKey: Hashable {
        let agent:Agent
        let token:String
        init(_ agent:Agent,_ raw:String) {
            self.agent = agent
            self.token = agent == .codex ? UUID(uuidString:String(raw.suffix(36)))?.uuidString ?? raw:raw
        }
        var thread:UUID? { agent == .codex ? UUID(uuidString:token):nil }
    }
    private var parentByFile:[URL:UUID] = [:]
    private var list:[SessionKey:AgentLiveSession] = [:]
    private struct OriginInput: Equatable {
        let file: URL?
        let owner: pid_t?
        let project: String?
    }
    private var originInputs: [SessionKey:OriginInput] = [:]
    private var sequence = 0
    private var lastCompletion:[SessionKey:Date] = [:]
    private var suppressed:[SessionKey:(date:Date,file:URL)] = [:]
    private let wantsDetails:Bool
    private let origins:Bool
    private mutating func listSession(_ item:SessionKey,stamp:Date,updating result:inout Update,
                                      parent:Int? = nil, file:URL? = nil, owner:pid_t? = nil, project:String? = nil) {
        if list[item] == nil {
            sequence += 1
            list[item] = AgentLiveSession(id:sequence,agent:item.agent,thread:item.thread,
                                         parent:parent,updated:stamp,state:.running)
        }
        guard var row = list[item] else { return }
        row.parent = parent
        if origins {
            if item.agent == .claude { row.claudeID = UUID(uuidString:item.token) }
            if let parent {
                row.origin = result.sessions.first { $0.id == parent }?.origin
            } else {
                let input = OriginInput(file:file, owner:owner, project:project)
                if originInputs[item] != input {
                    row.origin = AgentOrigin.read(file, agent:item.agent, project:project, owner:owner)
                    originInputs[item] = input
                }
            }
        }
        // Limit redraws to at most one every ten seconds for a busy stream.
        if abs(stamp.timeIntervalSince(row.updated)) >= 10 { row.updated = stamp }
        row.state = .running
        if let q = result.questions.first(where:{ SessionKey($0.agent,$0.session) == item }) {
            row.state = q.permission ? .permission:.question
        }
        list[item] = row
        result.sessions.append(row)
    }
    private struct Turn {
        let agent: Agent
        let time: Date
        let id: String?
        var log = AgentQuestionLog()
    }
    private struct Probe: Decodable {
        let sessionId, status: String
        var cwd: String?
    }
    private let codexRoot, claudeRoot, statusRoot: URL
    private let questions, preview: Bool
    let roots: [URL]
    var transcripts: [URL] { roots.filter { $0 != statusRoot } }
    private var running: [URL: Turn] = [:]
    private var began = Date.distantFuture
    private var finishedAt: [URL: Date] = [:]
    private var statuses: [URL: (probe: Probe, time: Date)] = [:]
    /// The session of every status file, for as long as Claude keeps the file.
    private var owners: [URL: String] = [:]
    /// Sessions that were closed, and when. Claude writes to the transcript once more while it quits.
    private var closed: [String: Date] = [:]
    /// Helpers of Codex have files of their own, but they are a part of the same task.
    private var helpers: [URL: Bool] = [:]
    // A tool may legitimately work for many minutes without producing output.
    // Completion and cancellation are immediate. This guards abandoned logs.
    static let timeout: TimeInterval = 30 * 60
    private struct Stamp: Equatable {
        let modified: Date
        let bytes: Int?
    }
    private var stamps: [URL: Stamp] = [:]

    init(home: URL, codex: Bool, claude: Bool, questions: Bool = true, preview: Bool = true, details:Bool = false, origins:Bool = false) {
        self.wantsDetails = details
        self.origins = origins
        self.questions = questions
        self.preview = preview
        // Both the file enumerator and FSEvents return physical paths, even for
        // a symlinked home or session directory. Keep all keys in that form.
        let physical = AgentFileIndex.physical
        let home = physical(home)
        codexRoot = physical(home.appendingPathComponent(".codex/sessions", isDirectory: true))
        claudeRoot = physical(home.appendingPathComponent(".claude/projects", isDirectory: true))
        statusRoot = physical(home.appendingPathComponent(".claude/sessions", isDirectory: true))
        roots = (codex ? [codexRoot] : []) + (claude ? [claudeRoot, statusRoot] : [])
    }

    /// Scan on startup or if filesystem events are lost. Open only recent files.
    private func recent(since: Date) -> [URL] {
        var files: [(file: URL, time: Date)] = []
        for root in transcripts {
            let entries = AgentFileIndex.shared.entries(in: root, since: since, shallow: root == claudeRoot)
            files += entries.prefix(128).map { ($0.url, $0.changed) }
        }
        // Status probes can outlive idle transcripts. Always check this small
        // directory and the owning process even when its contents look unchanged.
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey]
        if roots.contains(statusRoot), let paths = try? FileManager.default.contentsOfDirectory(
            at: statusRoot, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) {
            for file in paths where file.pathExtension == "json" {
                guard let info = try? file.resourceValues(forKeys: keys), info.isRegularFile == true,
                      let time = info.contentModificationDate else { continue }
                files.append((file, time))
            }
        }
        return files.sorted { $0.time > $1.time }.prefix(128).map(\.file)
    }

    /// The explicit refresh button also retries hosts which were unavailable
    /// while the tool was opening or replacing its transcript.
    mutating func refreshOrigins() { originInputs.removeAll() }

    /// An occasional metadata check recovers lost notifications, even if an
    /// app or a session directory first appeared while the Mac was asleep.
    func rescanPaths(discover: Bool, force: Bool = false, now: Date = Date()) -> [URL] {
        var paths = Set(running.keys).union(owners.keys)
        if discover { paths.formUnion(recent(since: now - Self.timeout)) }
        return paths.filter { path in
            if force || path.pathExtension == "json" { return true }
            var file = path
            file.removeAllCachedResourceValues()
            guard let info = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let modified = info.contentModificationDate else { return true }
            return stamps[path] != Stamp(modified: modified, bytes: info.fileSize)
        }
    }

    private static func session(_ file: URL) -> String { file.deletingPathExtension().lastPathComponent }

    /// The process or its status file is gone. Another one can go on with the same session.
    private mutating func close(_ file: URL, _ session: String?, at now: Date) {
        statuses[file] = nil
        let known = owners.removeValue(forKey: file)
        guard let session = session ?? known, !owners.values.contains(session) else { return }
        closed[session] = now
    }

    /// The first line of a Codex file names its source. It is a word for a task and an object for a helper.
    private mutating func isHelper(_ file: URL) -> Bool {
        if let known = helpers[file] { return known }
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        guard let start = try? handle.read(upToCount: 4096), !start.isEmpty else { return false }
        let line = String(decoding: start.prefix { $0 != 10 }, as: UTF8.self)
        let helper = line.contains("\"session_meta\"") && line.range(of: #""source"\s*:\s*\{\s*"sub_?agent""#, options: .regularExpression) != nil
        if wantsDetails,helper,
           let marker = line.range(of:#""parent_thread_id"\s*:\s*""#,options:.regularExpression) {
            let field = line[marker.upperBound...].prefix(while:{ $0 != "\"" })
            parentByFile[file] = UUID(uuidString:String(field))
        }
        helpers[file] = helper
        return helper
    }

    /// A nil list is a new baseline. An empty one only expires sessions without reading the disk.
    mutating func update(files: [URL]?, now: Date = Date()) -> Update {
        let cutoff = now - Self.timeout
        var result = Update()
        result.initial = files == nil
        if files == nil {
            running.removeAll()
            statuses.removeAll()
            began = now
            finishedAt.removeAll()
            stamps.removeAll()
            owners.removeAll()
            closed.removeAll()
            helpers.removeAll()
            originInputs.removeAll(); list.removeAll(); parentByFile.removeAll(); lastCompletion.removeAll(); suppressed.removeAll()
        }
        closed = closed.filter { $0.value > cutoff }
        helpers = helpers.filter { stamps[$0.key] != nil || files?.contains($0.key) == true }
        parentByFile = parentByFile.filter { helpers[$0.key] == true }
        lastCompletion = lastCompletion.filter { $0.value > cutoff }
        suppressed = suppressed.filter { $0.value.date > cutoff }
        finishedAt = finishedAt.filter { $0.value > cutoff }
        running = running.filter { $0.value.time > cutoff }
        statuses = statuses.filter { $0.value.time > cutoff }
        stamps = stamps.filter { $0.value.modified > cutoff }
        let changed = Set(files ?? recent(since: cutoff))
        for var file in changed {
            guard let root = roots.first(where: { file.path.hasPrefix($0.path + "/") }),
                  file.pathExtension == (root == statusRoot ? "json" : "jsonl") else { continue }
            if files != nil { file.removeAllCachedResourceValues() }
            let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey])
            guard let info, info.isRegularFile == true, let modified = info.contentModificationDate, modified > cutoff || root == statusRoot else {
                running[file] = nil
                stamps[file] = nil
                // Closing Claude removes its probe. Don't revive an old transcript left mid-turn.
                if root == statusRoot { close(file, nil, at: now) }
                continue
            }
            if root == statusRoot {
                guard let pid = Int32(Self.session(file)), pid > 0,
                      let size = info.fileSize, size <= 64 << 10, let data = try? Data(contentsOf: file),
                      var probe = try? JSONDecoder().decode(Probe.self, from: data) else { statuses[file] = nil; continue }
                probe.cwd = origins ? AgentOrigin.projectName(probe.cwd) : nil
                // A crash or a closed terminal leaves the file behind.
                guard getpgid(pid) >= 0 else { close(file, probe.sessionId, at: now); continue }
                owners[file] = probe.sessionId
                closed[probe.sessionId] = nil
                // Recent Claude Code versions explicitly distinguish working from waiting for input.
                statuses[file] = modified > cutoff ? (probe, min(modified, now)) : nil
                continue
            }
            let agent: Agent = root == codexRoot ? .codex : .claude
            let helper = agent == .codex && isHelper(file)
            if helper && (!wantsDetails || parentByFile[file] == nil) { continue }
            // Claude also keeps nested transcripts for tools and subagents of the same conversation.
            if agent == .claude && file.pathComponents.count != root.pathComponents.count + 2 { continue }
            let old = running[file], grown = (info.fileSize ?? 0) - (stamps[file]?.bytes ?? 0)
            stamps[file] = Stamp(modified: modified, bytes: info.fileSize)
            let since = files == nil ? nil : old?.time ?? max(began, finishedAt[file] ?? cutoff)
            guard let event = ActivityLine.latest(in: file, agent: agent, since: since),
                  event.time > cutoff, event.time <= now + 5 else { continue }
            let (state, time) = (event.state, event.time)
            if let old, time < old.time { continue }
            // A queued message begins in the same write as the end of the turn before it.
            let id = event.id ?? (state == .busy && agent == .codex && old != nil ? ActivityLine.turn(in: file, new: grown) : nil)
            if state == .busy {
                let key = SessionKey(agent,Self.session(file))
                if suppressed[key]?.file == file { suppressed[key] = nil; lastCompletion[key] = nil }
                if agent == .claude { lastCompletion[key] = nil }
                var turn = Turn(agent: agent, time: time, id: id ?? old?.id)
                if questions,!helper,let bytes = info.fileSize {
                    if let old, id == nil || old.id == nil || old.id == id { turn.log = old.log }
                    turn.log.read(file, agent: agent, size: bytes, cutoff: cutoff, preview: preview)
                }
                running[file] = turn
            } else {
                // A late completion from a previous turn may arrive after
                // the new task has started. Only its own ID can close it.
                if let old,let previous = old.id,let id,previous != id,
                   time > old.time,!event.sawStart { continue }
                let key = SessionKey(agent,Self.session(file))
                if agent == .codex { suppressed[key] = (time,file) }
                running[file] = nil
                finishedAt[file] = time
                // The end of one turn and a whole following turn can share
                // one FSEvent. Require evidence before celebrating a new ID.
                if let old, let was = old.id, let id, was != id, !event.sawStart { continue }
                // Reopening the app, expiring, cancellation and a repeated notification aren't finishes.
                if !helper,state == .done,(old != nil || event.sawStart),lastCompletion[key] != time {
                    if !result.finished.contains(agent) { result.finished.append(agent) }
                    lastCompletion[key] = time
                }
            }
        }
        var claude = Set<String>()
        let all = running.filter { file, turn in
            if turn.agent == .claude { return closed[Self.session(file)] == nil }
            let identity = SessionKey(.codex,Self.session(file))
            // Ignore a stale mirror on a completion, but allow the current
            // file to begin another turn even at the same timestamp.
            return parentByFile[file] == nil && (suppressed[identity].map { turn.time > $0.date || (file == $0.file && turn.time == $0.date) } ?? true)
        }
        var open = [SessionKey:(URL,Turn)]()
        for (file,turn) in all.sorted(by:{ $0.key.path < $1.key.path }) {
            let key = SessionKey(turn.agent,Self.session(file))
            if let current = open[key],current.1.time >= turn.time { continue }
            open[key] = (file,turn)
        }
        var timesByClaude = [String:Date]()
        for (file,turn) in open.values.sorted(by:{ $0.0.path < $1.0.path }) {
            if turn.agent == .codex { result.codex += 1 }
            else {
                let session = Self.session(file)
                claude.insert(session)
                timesByClaude[session] = turn.time
            }
            result.questions += turn.log.pending
        }
        for (probe, stamp) in statuses.values.sorted(by: { $0.time < $1.time }) {
            // A probe often lags behind a transcript write, in both directions.
            // Don't let a stale "idle" mask a new task or an old "busy" revive a finish.
            if running.contains(where: { path, turn in
                turn.agent == .claude && turn.time > stamp + 0.5 && Self.session(path) == probe.sessionId
            }) || finishedAt.contains(where: { path, time in
                time > stamp && Self.session(path) == probe.sessionId
            }) { continue }
            let session = probe.sessionId
            timesByClaude[session] = max(timesByClaude[session] ?? .distantPast,stamp)
            let asking = result.questions.contains { $0.agent == .claude && $0.session == session }
            switch probe.status {
            case "busy", "working", "running", "thinking", "executing": claude.insert(session)
            case "waiting_for_permission" where questions && !asking:
                result.questions.append(.init(agent: .claude, session: session, call: "permission", index: 0,
                                              text: nil, permission: true))
                claude.insert(session)
            case "waiting", "waiting_for_input", "waiting_for_permission":
                // A waiting process alone is often just an idle prompt.
                if !asking { claude.remove(session) }
            case "idle", "stopped":
                claude.remove(session)
                result.questions.removeAll { $0.agent == .claude && $0.session == session }
            default: break
            }
        }
        result.claude = claude.count
        if wantsDetails || origins {
            var active = Set<SessionKey>()
            for (key,entry) in open.sorted(by:{ $0.key.token < $1.key.token }) where key.agent == .codex {
                active.insert(key)
                listSession(key,stamp:entry.1.time,updating:&result,file:entry.0)
            }
            for label in claude.sorted() {
                let key = SessionKey(.claude,label)
                active.insert(key)
                let status = owners.first { $0.value == label }?.key
                let pid = status.flatMap { Int32(Self.session($0)) }
                let project = status.flatMap { statuses[$0]?.probe.cwd }
                listSession(key,stamp:timesByClaude[label] ?? now,updating:&result,
                            file:open[key]?.0,owner:pid,project:project)
            }
            for (file,parent) in parentByFile.sorted(by:{ $0.key.path < $1.key.path }) {
                let parentKey = SessionKey(.codex,parent.uuidString)
                let key = SessionKey(.codex,Self.session(file))
                guard active.contains(parentKey),let root = list[parentKey],let child = running[file],
                      !active.contains(key),root.parent == nil else { continue }
                active.insert(key)
                listSession(key,stamp:child.time,updating:&result,parent:root.id)
            }
            list = list.filter { active.contains($0.key) }
            originInputs = originInputs.filter { active.contains($0.key) }
            result.sessions.sort { $0.id < $1.id }
        }
        let times = all.values.map(\.time) + statuses.values.map(\.time) + parentByFile.keys.compactMap { running[$0]?.time }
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
    private var reported: AgentActivityScan.Update?
    private var nextDiscovery = Date.distantPast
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
                    if flags[i] & UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged |
                                         kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped) != 0 {
                        watcher.reconcile(discover: true, force: true)
                        return
                    }
                    if flags[i] & UInt32(kFSEventStreamEventFlagItemIsDir) != 0,
                       flags[i] & UInt32(kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemRemoved) != 0 {
                        AgentFileIndex.shared.invalidate(watcher.scan.transcripts)
                    }
                    changed.append(URL(fileURLWithPath: String(cString: names[i]), isDirectory: false))
                }
                AgentFileIndex.shared.changed(changed)
                watcher.refresh(changed)
            }
            let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot)
            stream = FSEventStreamCreate(nil, callback, &context, scan.roots.map(\.path) as CFArray,
                                         FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.18, flags)
            if let stream {
                FSEventStreamSetDispatchQueue(stream, queue)
                if !FSEventStreamStart(stream) {
                    FSEventStreamInvalidate(stream)
                    FSEventStreamRelease(stream)
                    self.stream = nil
                } else {
                    AgentFileIndex.shared.start(scan.transcripts)
                }
            }
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                self.reconcile(discover: self.stream == nil || Date() >= self.nextDiscovery)
            }
            timer.resume()
            nextDiscovery = Date() + 45
            refresh(nil)
        }
    }

    func rescan(completion: (@MainActor () -> Void)? = nil) {
        queue.async { [weak self] in
            self?.reconcile(discover: true, force: true)
            if let completion { DispatchQueue.main.async { completion() } }
        }
    }

    private func reconcile(discover: Bool, force: Bool = false) {
        if discover {
            nextDiscovery = Date() + 45
            if force || stream == nil { AgentFileIndex.shared.invalidate(scan.transcripts) }
        }
        if force { scan.refreshOrigins() }
        refresh(scan.rescanPaths(discover: discover, force: force))
    }

    private func refresh(_ files: [URL]?) {
        let update = scan.update(files: files)
        let untilCheck: TimeInterval = stream == nil ? 5 : update.expires == nil ? 45 : 4
        let delay = min(untilCheck, nextDiscovery.timeIntervalSinceNow, update.expires?.timeIntervalSinceNow ?? 45)
        timer.schedule(wallDeadline: .now() + max(0.1, delay), leeway: .milliseconds(250))
        if let reported, reported.matches(update), update.finished.isEmpty { return }
        reported = update
        publish?(update)
    }

    func stop() {
        queue.async { [self] in
            timer.cancel()
            guard let stream else { return }
            AgentFileIndex.shared.stop(scan.transcripts)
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
    @Published private(set) var snapshot = AgentActivityScan.Update()
    var codexCount: Int { snapshot.codex }
    var claudeCount: Int { snapshot.claude }
    var onFinished: ((Agent) -> Void)?
    var onQuestion: (() -> Void)?
    private var watcher: AgentSessionWatcher?
    private var enabled = (false, false, false, false, false, false)
    private let home: URL

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }
    deinit { watcher?.stop() }

    func rescan(completion: (@MainActor () -> Void)? = nil) {
        guard let watcher else { completion?(); return }
        watcher.rescan(completion: completion)
    }

    func configure(codex: Bool, claude: Bool, questions: Bool = true, preview: Bool = true,details:Bool = false, origins:Bool = false) {
        let previousOrigins = enabled.5
        guard enabled != (codex, claude, questions, preview, details, origins) else { return }
        enabled = (codex, claude, questions, preview, details, origins)
        watcher?.stop()
        watcher = nil
        var retained = snapshot
        if !codex { retained.codex = 0 }
        if !claude { retained.claude = 0 }
        retained.questions.removeAll { !questions || !preview || ($0.agent == .codex ? !codex : !claude) }
        retained.sessions.removeAll { previousOrigins != origins || !(details || origins) || ($0.agent == .codex ? !codex:!claude) }
        if !snapshot.matches(retained) { snapshot = retained }
        guard codex || claude else { return }
        let next = AgentSessionWatcher(scan: AgentActivityScan(home: home, codex: codex, claude: claude,
                                                               questions: questions, preview: preview, details:details, origins:origins))
        watcher = next
        next.publish = { [weak self, weak next] update in
            DispatchQueue.main.async { [weak self, weak next] in
                guard let self, let next, self.watcher === next else { return }
                let known = Set(self.snapshot.questions.map(\.id))
                if !update.initial && update.questions.contains(where:{ !known.contains($0.id) }) { self.onQuestion?() }
                if !self.snapshot.matches(update) { self.snapshot = update }
                for agent in update.finished { self.onFinished?(agent) }
            }
        }
        next.start()
    }
}
