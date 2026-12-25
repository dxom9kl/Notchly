import Foundation

@main
struct AgentActivityTests {
    @MainActor
    static func main() async throws {
        // Compact targets, including an external display with no physical camera.
        var strip = AgentActivity()
        precondition(strip.side == 0 && !strip.hit(25, camera: 0))
        precondition(strip.downloadHit(100, camera: 180, playing: true))
        precondition(!strip.downloadHit(-100, camera: 180, playing: true))
        precondition(!strip.downloadHit(0, camera: 180, playing: false))
        strip.codex.update(1)
        precondition(!strip.downloadHit(-100, camera: 180, playing: false))
        precondition(strip.compactSide(downloading: true) == strip.side)
        precondition(strip.side == 36 && strip.hit(-100, camera: 180) && !strip.hit(100, camera: 180))
        let limit = AgentUsage.Window(minutes: 300, share: 0.17, resets: nil)
        let sample = AgentUsage(windows: [limit], seen: .now)
        strip.showLimits([.codex: sample, .claude: sample])
        precondition(strip.codex.windows == [limit] && strip.claude.windows.isEmpty && strip.side >= 52)
        strip.showLimits([:])
        precondition(strip.codex.windows.isEmpty && strip.side == 36)
        precondition(!strip.hit(-50, camera: 180) && strip.hit(-20, camera: 0))
        strip.claude.update(2)
        precondition(strip.both && strip.side >= 44 && strip.hit(100, camera: 180))
        precondition(strip.compactSide(downloading: true) == strip.side + AgentActivity.downloadSlot)
        precondition(strip.compactSide(downloading: false) == strip.side)
        precondition(!strip.downloadHit(100, camera: 180, playing: false))
        precondition(strip.downloadHit(90 + strip.side + 12, camera: 180, playing: true))
        var single = strip
        single.codex.update(0)
        precondition(single.downloadHit(-100, camera: 180, playing: true))
        precondition(!single.downloadHit(100, camera: 180, playing: true))
        strip.claude.update(1)
        strip.claude.finished = true
        precondition(strip.completed && strip.claude.count == 1 && strip.side >= 80)
        strip.claude.update(2)
        precondition(!strip.completed && strip.claude.visible)
        strip.claude.update(0)
        strip.codex.update(0)
        strip.codex.finished = true
        precondition(strip.hit(100, camera: 180) && strip.hit(-100, camera: 180))
        precondition(strip.downloadHit(strip.side + 12, camera: 0, playing: false))

        let manager = FileManager.default, now = Date()
        // FSEvents reports /private/var even if the temporary directory starts with /var.
        let path = try manager.temporaryDirectory.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath!
        let home = URL(fileURLWithPath: path).appendingPathComponent("Activity-\(UUID().uuidString)")
        try manager.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: home) }

        let first = home.appendingPathComponent(".codex/sessions/2025/09/01/one.jsonl")
        let second = first.deletingLastPathComponent().appendingPathComponent("two.jsonl")
        let claude = home.appendingPathComponent(".claude/projects/project/chat.jsonl")
        let child = home.appendingPathComponent(".claude/projects/project/chat/subagents/child.jsonl")
        let probe = home.appendingPathComponent(".claude/sessions/\(getpid()).json")
        func write(_ file: URL, _ text: String) throws {
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        func line(_ text: String, _ age: Double = 0) -> String {
            let date = (now - age).ISO8601Format(.init(includingFractionalSeconds: true))
            return #"{ "timestamp":"\#(date)",\#(text)}"# + "\n"
        }
        let start = line(#""type":"event_msg","payload":{"type":"task_started","turn_id":"turn"}"#)
        let end = line(#""type":"event_msg","payload":{"type":"task_complete","turn_id":"turn"}"#)
        let cancelled = line(#""type":"event_msg","payload":{"type":"turn_aborted"}"#)
        let user = line(#""type":"user","message":{"role":"user"}"#)
        let tool = line(#""type":"assistant","message":{"stop_reason":"tool_use"}"#)
        let answer = line(#""type":"assistant","message":{"stop_reason":"end_turn"}"#)
        var scan = AgentActivityScan(home: home, codex: true, claude: true)

        // Neither a completed task nor an old record in a newly copied file is active.
        try write(first, start + end)
        try write(second, line(#""type":"event_msg","payload":{"type":"turn_started"}"#, 3600))
        try write(claude, user + answer)
        try write(child, tool)
        let baseline = scan.update(files: nil, now: now)
        precondition(baseline.codex == 0 && baseline.claude == 0 && baseline.finished.isEmpty)

        // Real starts, trailing partial lines and two concurrent tasks.
        try write(first, start + line(#""type":"event_msg","payload":{"type":"token_count"}"#) + "{")
        try write(second, start)
        try write(claude, user + tool)
        let active = scan.update(files: nil, now: now)
        precondition(active.codex == 2 && active.claude == 1 && active.finished.isEmpty, "\(active)")
        // The enumerator and FSEvents can spell the same home as /private/var instead of /var.
        let shortPath = manager.temporaryDirectory.appendingPathComponent(home.lastPathComponent)
        var aliased = AgentActivityScan(home: shortPath, codex: true, claude: true)
        let snapshot = aliased.update(files: nil, now: now)
        precondition(snapshot.codex == 2 && snapshot.claude == 1)
        // The end of a turn that nobody saw begin: nothing runs in the file any more, and that is no news.
        try write(first, start + line(#""type":"event_msg","payload":{"type":"task_complete","turn_id":"other"}"#))
        let queued = scan.update(files: [first], now: now)
        precondition(queued.codex == 1 && queued.finished.isEmpty)
        try write(first, start + line(#""type":"response_item","payload":{"type":"reasoning"}"#))
        precondition(scan.update(files: [first], now: now + 1).codex == 2)
        scan = AgentActivityScan(home: home, codex: true, claude: true)
        try write(first, start)
        precondition(scan.update(files: nil, now: now).codex == 2)
        // A helper of Codex is a part of the same task.
        let helper = first.deletingLastPathComponent().appendingPathComponent("helper.jsonl")
        try write(helper, line(#""type":"session_meta","payload":{"id":"x","source":{"subagent":"review"}}"#) + start)
        precondition(scan.update(files: [helper], now: now).codex == 2)
        try write(helper, line(#""type":"session_meta","payload":{"id":"x","source":"cli"}"#))
        try manager.removeItem(at: helper)
        precondition(scan.update(files: [helper], now: now).codex == 2)
        try write(first, start + end)
        let completed = scan.update(files: [first, first], now: now)
        precondition(completed.codex == 1 && completed.finished == [.codex])
        precondition(scan.update(files: [first], now: now).finished.isEmpty)
        try write(second, start + cancelled)
        let stopped = scan.update(files: [second], now: now)
        precondition(stopped.codex == 0 && stopped.finished.isEmpty)
        try write(second, start)
        precondition(scan.update(files: [second], now: now).codex == 1)
        try write(second, start + line(#""type":"event_msg","payload":{"type":"task_complete","error":{"message":"failed"}}"#))
        let failed = scan.update(files: [second], now: now)
        precondition(failed.codex == 0 && failed.finished.isEmpty)

        // A live status file can mark a session as waiting. It doesn't count as a second session.
        try write(probe, #"{"sessionId":"chat","status":"waiting"}"#)
        precondition(scan.update(files: [probe], now: now).claude == 0)
        try write(probe, #"{"sessionId":"chat","status":"busy"}"#)
        precondition(scan.update(files: [probe], now: now).claude == 1)
        try write(claude, tool + answer + line(#""type":"system","subtype":"turn_duration""#))
        try write(probe, #"{"sessionId":"chat","status":"idle"}"#)
        let done = scan.update(files: [claude, probe], now: now)
        precondition(done.claude == 0 && done.finished == [.claude])
        // Claude writes to the transcript once more while it quits. That is no new turn.
        try manager.removeItem(at: probe)
        try write(claude, user)
        precondition(scan.update(files: [probe, claude], now: now).claude == 0)
        precondition(scan.update(files: [claude], now: now).claude == 0)
        // Going on with the same session is one.
        try write(probe, #"{"sessionId":"chat","status":"busy"}"#)
        precondition(scan.update(files: [probe, claude], now: now).claude == 1)
        // The terminal was closed, and its file stayed behind.
        let dead = probe.deletingLastPathComponent().appendingPathComponent("999999.json")
        let other = claude.deletingLastPathComponent().appendingPathComponent("lost.jsonl")
        try write(other, user)
        precondition(scan.update(files: [other], now: now).claude == 2)
        try write(dead, #"{"sessionId":"lost","status":"busy"}"#)
        precondition(scan.update(files: [dead], now: now).claude == 1)
        // A status that hasn't changed for an hour still belongs to its session.
        try write(probe, #"{"sessionId":"chat","status":"busy"}"#)
        try manager.setAttributes([.modificationDate: now - 3600], ofItemAtPath: probe.path)
        var late = AgentActivityScan(home: home, codex: false, claude: true)
        precondition(late.update(files: nil, now: now).claude == 1)
        try manager.removeItem(at: probe)
        let quit = late.update(files: [probe], now: now)
        precondition(quit.claude == 0 && quit.expires == nil)
        for file in [dead, other] { try manager.removeItem(at: file) }
        try write(probe, #"{"sessionId":"chat","status":"busy"}"#)
        _ = scan.update(files: [probe, dead, other], now: now)
        // Esc in the middle of a turn, seen by nothing but the transcript.
        try write(claude, user + tool + line(#""type":"user","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user]"}]}"#))
        var stopping = AgentActivityScan(home: home, codex: false, claude: true)
        try write(other, user + tool)
        try manager.removeItem(at: probe)
        precondition(stopping.update(files: nil, now: now).claude == 1)
        try write(other, user + tool + line(#""type":"user","message":{"role":"user","content":"[Request interrupted by user for tool use]"}"#))
        let escaped = stopping.update(files: [other], now: now)
        precondition(escaped.claude == 0 && escaped.finished.isEmpty)
        try manager.removeItem(at: other)
        try write(probe, #"{"sessionId":"chat","status":"busy"}"#)
        _ = scan.update(files: [probe, claude], now: now)
        try write(claude, user + line(#""type":"assistant","quotaLimits":{"status":"rejected"}"#))
        try write(probe, #"{"sessionId":"chat","status":"idle"}"#)
        _ = scan.update(files: [probe], now: now)
        let rejected = scan.update(files: [claude], now: now)
        precondition(rejected.claude == 0 && rejected.finished.isEmpty)

        try write(claude, tool)
        try write(probe, #"{"sessionId":"chat","status":"busy"}"#)
        precondition(scan.update(files: [probe, claude], now: now).claude == 1)
        try manager.removeItem(at: probe)
        let closed = scan.update(files: [probe], now: now)
        precondition(closed.claude == 0 && closed.finished.isEmpty)

        try write(first, start)
        try write(claude, user)
        try write(probe, #"{"sessionId":"chat","status":"busy"}"#)
        let before = scan.update(files: [first, claude, probe], now: now)
        precondition(before.codex == 1 && before.claude == 1 && before.expires != nil)
        let after = scan.update(files: [], now: now + AgentActivityScan.timeout + 1)
        precondition(after.codex == 0 && after.claude == 0 && after.expires == nil && after.finished.isEmpty)
        var disabled = AgentActivityScan(home: home, codex: false, claude: false)
        let ignored = disabled.update(files: [first, claude], now: now)
        precondition(ignored.codex == 0 && ignored.claude == 0)
        try manager.removeItem(at: probe)

        // A long build, a large result and a lost file event must not make
        // the badge vanish or force a restart of monitoring.
        var long = AgentActivityScan(home: home, codex: true, claude: true)
        let compacted = line(#""type":"compacted","payload":{"body":"\#(String(repeating: "a", count: 2 << 20))"}"#)
        let beganLongAgo = line(#""type":"event_msg","payload":{"type":"task_started","turn_id":"turn"}"#, 510)
        try write(first, beganLongAgo + compacted)
        try write(claude, line(#""type":"assistant","message":{"stop_reason":"tool_use"}"#, 540))
        let longState = long.update(files: nil, now: now)
        precondition(longState.codex == 1 && longState.claude == 1 && longState.finished.isEmpty)
        let silent = long.update(files: [], now: now + 360)
        precondition(silent.codex == 1 && silent.claude == 1)
        precondition(long.rescanPaths(discover: false, now: now).isEmpty)
        try write(first, start + end)
        let missedEnd = long.rescanPaths(discover: false, now: now)
        precondition(missedEnd == [first])
        precondition(long.update(files: missedEnd, now: now).finished == [.codex])
        let item = line(#""type":"event_msg","payload":{"type":"item_completed","turn_id":"other"}"#)
        try write(second, item)
        let lostStart = long.rescanPaths(discover: true, now: now)
        precondition(lostStart.contains(second))
        precondition(long.update(files: lostStart, now: now).codex == 1)
        try write(second, line(#""type":"event_msg","payload":{"type":"error","will_retry":true}"#))
        precondition(long.update(files: [second], now: now).codex == 1)
        try write(second, cancelled)
        precondition(long.update(files: [second], now: now).codex == 0)
        try write(probe, #"{"sessionId":"chat","status":"idle"}"#)
        try manager.setAttributes([.modificationDate: now - 60], ofItemAtPath: probe.path)
        try write(claude, user)
        precondition(long.update(files: [probe, claude], now: now).claude == 1)
        try manager.removeItem(at: probe)
        try write(first, start)

        // Writes batched by macOS count once, but a pre-existing finish never does.
        var batch = AgentActivityScan(home: home, codex: true, claude: true)
        _ = batch.update(files: nil, now: now)
        let quick = home.appendingPathComponent(".codex/sessions/quick.jsonl")
        try write(quick, start + end)
        precondition(batch.update(files: [quick], now: now).finished.isEmpty)
        let short = line(#""type":"event_msg","payload":{"type":"task_started","turn_id":"quick"}"#, -0.1)
            + line(#""type":"event_msg","payload":{"type":"task_complete","turn_id":"quick"}"#, -0.2)
        try write(quick, start + end + short)
        precondition(batch.update(files: [quick], now: now + 1).finished == [.codex])
        precondition(batch.update(files: [quick], now: now + 1).finished.isEmpty)
        try write(quick, start)
        precondition(batch.update(files: [quick], now: now).codex == 2)
        try write(quick, start + end + short)
        let swapped = batch.update(files: [quick], now: now + 1)
        precondition(swapped.codex == 1 && swapped.finished == [.codex])
        let forced = batch.rescanPaths(discover: true, force: true)
        precondition(forced.contains(quick) && batch.update(files: forced, now: now + 1).finished.isEmpty)
        try manager.removeItem(at: quick)

        // Exercise the actual watcher using only temporary files.
        let monitor = AgentActivityMonitor(home: home)
        var finished: [Agent] = []
        monitor.onFinished = { finished.append($0) }
        monitor.configure(codex: true, claude: false)
        for _ in 0..<100 where monitor.codexCount == 0 { try await Task.sleep(for: .milliseconds(50)) }
        precondition(monitor.codexCount == 1 && monitor.claudeCount == 0 && finished.isEmpty)
        try write(first, start + end)
        for _ in 0..<100 where finished.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        precondition(monitor.codexCount == 0 && finished == [.codex])
        let next = home.appendingPathComponent(".codex/sessions/2026/02/02/new.jsonl")
        try write(next, start)
        for _ in 0..<100 where monitor.codexCount == 0 { try await Task.sleep(for: .milliseconds(50)) }
        precondition(monitor.codexCount == 1)
        try manager.removeItem(at: next)
        for _ in 0..<100 where monitor.codexCount > 0 { try await Task.sleep(for: .milliseconds(50)) }
        precondition(monitor.codexCount == 0 && finished == [.codex])
        monitor.configure(codex: true, claude: true)
        for _ in 0..<100 where monitor.claudeCount == 0 { try await Task.sleep(for: .milliseconds(50)) }
        precondition(monitor.claudeCount == 1)
        try write(next, start)
        await withCheckedContinuation { finished in monitor.rescan { finished.resume() } }
        precondition(monitor.claudeCount == 1 && monitor.codexCount == 1 && finished == [.codex])
        try write(claude, answer)
        for _ in 0..<100 where monitor.claudeCount > 0 { try await Task.sleep(for: .milliseconds(50)) }
        precondition(monitor.codexCount == 1 && finished == [.codex, .claude])
        try write(claude, user)
        for _ in 0..<100 where monitor.claudeCount == 0 { try await Task.sleep(for: .milliseconds(50)) }
        precondition(monitor.claudeCount == 1)
        try write(claude, answer)
        monitor.configure(codex: false, claude: false)
        try await Task.sleep(for: .milliseconds(500))
        precondition(monitor.codexCount == 0 && monitor.claudeCount == 0 && finished == [.codex, .claude])
        print("PASS — local agent sessions, concurrent turns, completion, interruption, expiry and file events")
    }
}
