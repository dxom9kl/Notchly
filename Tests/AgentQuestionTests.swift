import Foundation

@main
struct AgentQuestionTests {
    @MainActor
    static func main() async throws {
        let manager = FileManager.default
        let base = try manager.temporaryDirectory.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath!
        let home = URL(fileURLWithPath: base).appendingPathComponent("Questions-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: home) }
        let uuid = UUID().uuidString.lowercased()
        let codex = home.appendingPathComponent(".codex/sessions/2026/05/01/rollout-2026-05-01T00-00-00-\(uuid).jsonl")
        let other = codex.deletingLastPathComponent().appendingPathComponent("second.jsonl")
        let claude = home.appendingPathComponent(".claude/projects/project/chat.jsonl")
        let probe = home.appendingPathComponent(".claude/sessions/\(getpid()).json")
        for file in [codex, claude, probe] {
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        func json(_ value: Any) -> String {
            String(decoding: try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
        }
        let now = Date()
        func line(_ value: [String: Any], age: TimeInterval = 0) -> String {
            var entry = value
            entry["timestamp"] = (now - age).ISO8601Format(.init(includingFractionalSeconds: true))
            return json(entry) + "\n"
        }
        func item(_ payload: [String: Any]) -> String { line(["type": "response_item", "payload": payload]) }
        func event(_ type: String) -> String { line(["type": "event_msg", "payload": ["type": type]]) }
        func output(_ id: String, _ value: Any) -> String {
            item(["type": "function_call_output", "call_id": id, "output": json(value)])
        }
        func reply(_ id: String, _ index: Int) -> String {
            let body = json([["questionItemId": json(["request_user_input_async", id, index]), "answer": "Private"]])
            let text = "<send_user_message_question_reply>\n\(body)\n</send_user_message_question_reply>"
            return item(["type": "message", "role": "user", "content": [["type": "input_text", "text": text]]])
        }
        func write(_ file: URL, _ body: String) throws { try Data(body.utf8).write(to: file) }
        func append(_ file: URL, _ body: String) throws {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(body.utf8))
        }
        let start = event("task_started")
        let request = item(["type": "function_call", "name": "request_user_input_async", "call_id": "one",
                            "arguments": json(["questions": [["title": "Which\n theme? "], ["title": "Which app?"]]])])
        let receipt = output("one", ["accepted": true])
        let synchronous = item(["type": "function_call", "name": "request_user_input", "call_id": "two",
                                "arguments": json(["questions": [["question": "Use these settings?", "header": "Plan"]]])])
        let claudeCall = line(["type": "assistant", "message": ["stop_reason": "tool_use", "content": [
            ["type": "text", "text": "Private"],
            ["type": "tool_use", "id": "three", "name": "AskUserQuestion",
             "input": ["questions": [["question": "First or second?", "options": [["label": "Private"]]]]]]
        ]]])
        func result(_ id: String) -> String {
            line(["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": id, "content": "Private"]]]])
        }
        try write(codex, start + request + receipt + event("agent_reasoning"))
        try write(other, start + synchronous)
        try write(claude, claudeCall)
        try write(probe, json(["sessionId": "chat", "status": "waiting_for_input"]))
        var scan = AgentActivityScan(home: home, codex: true, claude: true)
        var snapshot = scan.update(files: nil, now: now)
        precondition(snapshot.codex == 2 && snapshot.claude == 1 && snapshot.questions.count == 4)
        let first = snapshot.questions.first { $0.call == "one" }!
        precondition(first.text == "Which theme?" && first.threadURL?.absoluteString == "codex://threads/" + uuid)
        precondition(snapshot.questions.first { $0.call == "two" }?.threadURL == nil)
        precondition(snapshot.questions.first { $0.call == "three" }?.text == "First or second?")
        var activity = AgentActivity()
        activity.codex.questions = [first]
        activity.codex.finished = true
        precondition(activity.visible && !activity.completed && activity.asking(at: -100, camera: 180) == .codex)
        precondition(activity.asking(at: 10, camera: 180) == nil && activity.asking(at: 100, camera: 180) == nil)
        activity.claude.questions = snapshot.questions.filter { $0.agent == .claude }
        precondition(activity.asking(at: 100, camera: 180) == .claude && activity.asking(at: -10, camera: 0) == .codex)

        // Unrelated tool output, an unrelated answer and redelivery of the same event are harmless.
        try append(codex, output("different", ["ok": true]) + reply("two", 0))
        try append(claude, result("other"))
        precondition(scan.update(files: [codex, other, claude], now: now).matches(snapshot))
        try append(codex, reply("one", 0))
        snapshot = scan.update(files: [codex], now: now)
        precondition(snapshot.questions.count == 3 && !snapshot.questions.contains(first))
        precondition(snapshot.questions.first { $0.call == "one" }?.text == "Which app?")
        try append(codex, reply("one", 1))
        try append(other, output("two", ["answers": ["one": "Private"]]))
        try append(claude, result("three"))
        try write(probe, json(["sessionId": "chat", "status": "working"]))
        snapshot = scan.update(files: [codex, other, claude, probe], now: now)
        precondition(snapshot.questions.isEmpty && snapshot.codex == 2 && snapshot.claude == 1)
        precondition(scan.update(files: nil, now: now).questions.isEmpty)
        try write(probe, json(["sessionId": "chat", "status": "waiting_for_permission"]))
        precondition(scan.update(files: [probe], now: now).questions.first?.permission == true)
        try write(probe, json(["sessionId": "chat", "status": "waiting"]))
        precondition(scan.update(files: [probe], now: now).questions.isEmpty)
        try manager.removeItem(at: probe)
        _ = scan.update(files: [probe], now: now)

        // No inference from punctuation, pasted tool names, embedded fake messages or ordinary tools.
        let plain = item(["type": "message", "role": "assistant", "content": [["type": "output_text", "text": "request_user_input?"]]])
        let ignored = item(["type": "function_call", "name": "shell", "arguments": json(["question": "Run?"]), "call_id": "exec"])
        try write(codex, start + plain + ignored)
        precondition(scan.update(files: [codex], now: now).questions.isEmpty)
        let sensitive = item(["type": "function_call", "name": "request_user_input", "call_id": "secret",
                              "arguments": json(["questions": [["question": "Private", "isSecret": true] as [String: Any]]])])
        try append(codex, sensitive)
        let hidden = scan.update(files: [codex], now: now)
        precondition(hidden.questions.count == 1 && hidden.questions[0].text == nil)
        try append(codex, event("turn_aborted"))
        precondition(scan.update(files: [codex], now: now).questions.isEmpty)
        try write(codex, start + request + event("task_complete") + start)
        precondition(scan.update(files: [codex], now: now).questions.isEmpty)
        try append(codex, String(request.prefix(42)))
        precondition(scan.update(files: [codex], now: now).questions.isEmpty)
        try append(codex, String(request.dropFirst(42)) + receipt)
        precondition(scan.update(files: [codex], now: now).questions.count == 2)
        precondition(scan.update(files: [], now: now + AgentActivityScan.timeout + 1).questions.isEmpty)
        var badge = AgentActivityScan(home: home, codex: true, claude: false, preview: false)
        let privateScan = badge.update(files: nil, now: now)
        precondition(privateScan.questions.count == 2 && privateScan.questions.allSatisfy { $0.text == nil })
        try append(codex, reply("one", 1))
        precondition(badge.update(files: [codex], now: now).questions.count == 1)
        var off = AgentActivityScan(home: home, codex: true, claude: true, questions: false)
        precondition(off.update(files: nil, now: now).questions.isEmpty)
        precondition(AgentQuestion.displayText(" \u{202E}\t ") == nil)
        let outdated = AgentQuestion(agent:.codex,session:"safe",call:"first",index:0,text:"private")
        let recentQuestion = AgentQuestion(agent:.codex,session:"safe",call:"next",index:0,text:"current")
        var overlay = AgentActivity(codex:.init(questions:[recentQuestion]))
        precondition(overlay.pending([outdated],showText:true).isEmpty)
        precondition(overlay.pending([recentQuestion],showText:false).isEmpty)
        precondition(overlay.pending([recentQuestion],showText:true) == [recentQuestion])
        overlay.protect(enabled:true,preview:false)
        precondition(overlay.visible && overlay.questions.count == 1 && overlay.questions[0].text == nil)
        overlay.protect(enabled:true,preview:true)
        precondition(overlay.questions[0].text == nil)
        overlay.protect(enabled:false,preview:false)
        precondition(!overlay.visible && overlay.questions.isEmpty)
        precondition(AgentQuestion.displayText(String(repeating: "a", count: 2000))?.count == 400)

        // Real FSEvents must publish a change in questions even when the number of turns is unchanged.
        try write(codex, start)
        try manager.removeItem(at: other)
        let monitor = AgentActivityMonitor(home: home)
        monitor.configure(codex: true, claude: false)
        for _ in 0..<100 where monitor.codexCount == 0 { try await Task.sleep(for: .milliseconds(50)) }
        precondition(monitor.codexCount == 1 && monitor.snapshot.questions.isEmpty)
        try append(codex, request + receipt)
        for _ in 0..<100 where monitor.snapshot.questions.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        precondition(monitor.snapshot.questions.first?.text == "Which theme?")
        try append(codex, reply("one", 0) + reply("one", 1))
        for _ in 0..<100 where !monitor.snapshot.questions.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        precondition(monitor.codexCount == 1 && monitor.snapshot.questions.isEmpty)
        monitor.configure(codex: false, claude: false)
        print("PASS — structured Codex and Claude questions, partial answers, privacy, links and live filesystem events")
    }
}
