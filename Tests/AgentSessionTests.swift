import Foundation

@main
struct AgentSessionTests {
    static func main() throws {
        let fm = FileManager.default
        let physical = try fm.temporaryDirectory.resourceValues(forKeys:[.canonicalPathKey]).canonicalPath!
        let root = URL(fileURLWithPath:physical,isDirectory:true).appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at:root) }
        let logs = root.appendingPathComponent(".codex/sessions")
        try fm.createDirectory(at:logs,withIntermediateDirectories:true)
        let now = Date()
        let session = UUID()
        let main = logs.appendingPathComponent("rollout-\(session.uuidString.lowercased()).jsonl")
        let second = logs.appendingPathComponent("second.jsonl")
        let copy = logs.appendingPathComponent("mirror-\(session.uuidString).jsonl")
        let child = logs.appendingPathComponent("rollout-\(UUID().uuidString).jsonl")
        let header = #"{"type":"session_meta","payload":{"source":{"subagent":{"thread_spawn":{"parent_thread_id":"\#(session.uuidString.lowercased())"}}}}}"# + "\n"
        func line(_ id:String,_ time:Double,_ event:String = "task_started") -> String {
            let stamp = now.addingTimeInterval(time).ISO8601Format(.init(includingFractionalSeconds:true))
            return #"{"timestamp":"\#(stamp)","type":"event_msg","payload":{"type":"\#(event)","turn_id":"\#(id)"}}"# + "\n"
        }
        func save(_ url:URL,_ text:String) throws { try Data(text.utf8).write(to:url) }
        let one = line("old",-4)
        let two = one + line("new",-3)
        let late = two + line("old",-2,"task_complete")
        let finish = late + line("new",-1,"task_complete")
        try save(main,one)
        try save(second,line("parallel",-3))
        try save(child,header+line("helper",-2))
        var simple = AgentActivityScan(home:root,codex:true,claude:false)
        let start = simple.update(files:nil,now:now)
        precondition(start.sessions.isEmpty && start.codex == 2)
        var scan = AgentActivityScan(home:root,codex:true,claude:false,details:true)
        precondition(scan.roots.contains(where:{ main.path.hasPrefix($0.path+"/") }))
        let snapshot = scan.update(files:nil,now:now)
        let row = snapshot.sessions.first { $0.thread == session }!
        precondition(snapshot.codex == 2 && snapshot.sessions.count == 3)
        precondition(snapshot.sessions.allSatisfy { $0.origin == nil && $0.claudeID == nil })
        precondition(snapshot.sessions.first(where:{ $0.parent == row.id })?.agent == .codex)
        precondition(row.threadURL?.absoluteString == "codex://threads/"+session.uuidString.lowercased())
        precondition(snapshot.sessions.first(where:{ $0.thread == nil })?.threadURL == nil)
        try save(main,two)
        try save(copy,two)
        let mirroring = scan.update(files:[main,copy],now:now)
        precondition(mirroring.codex == 2 && mirroring.sessions.count == 3)
        precondition(mirroring.sessions.first(where:{ $0.thread == session })?.id == row.id)
        try save(main,late)
        let delayed = scan.update(files:[main],now:now)
        precondition(delayed.finished.isEmpty && delayed.codex == 2)
        try fm.removeItem(at:copy)
        precondition(scan.update(files:[copy],now:now).codex == 2)
        try save(main,finish)
        let done = scan.update(files:[main],now:now)
        precondition(done.codex == 1 && done.sessions.count == 1 && done.finished == [.codex],String(describing:done))
        try save(copy,finish)
        precondition(scan.update(files:[copy],now:now).finished.isEmpty)
        let trimmed = scan.update(files:[],now:now+AgentActivityScan.timeout)
        precondition(trimmed.codex == 0 && trimmed.sessions.isEmpty && trimmed.expires == nil)
        // A second subscriber reuses the snapshot. Writes, renames, lost
        // stream events and teardown must never leave metadata stuck.
        let index = AgentFileIndex()
        let watched = scan.transcripts
        index.start(watched)
        index.start(watched)
        func entries(_ shallow: Bool = false) -> [URL:Int] {
            Dictionary(uniqueKeysWithValues:index.entries(in:logs,since:now-120,shallow:shallow).map { ($0.url,$0.size) })
        }
        let cached = entries()
        try save(main,one)
        precondition(entries() == cached)
        let check = Date()
        precondition(index.entries(in:logs,since:now-120,now:check+45).first { $0.url == main }?.size == cached[main])
        precondition(index.entries(in:logs,since:now-120,now:check+301).first { $0.url == main }?.size == one.utf8.count)
        // Return to the real clock and confirm live notifications still win.
        try save(main,two)
        precondition(entries()[main] == two.utf8.count)
        try save(main,one)
        index.changed([main])
        precondition(entries()[main] == one.utf8.count)
        try fm.removeItem(at:main)
        index.changed([main])
        precondition(entries()[main] == nil)
        try save(main,two)
        index.invalidate(watched)
        precondition(entries()[main] == two.utf8.count)
        index.stop(watched)
        let deep = logs.appendingPathComponent("a/b/nested.jsonl")
        try fm.createDirectory(at:deep.deletingLastPathComponent(),withIntermediateDirectories:true)
        try save(deep,one)
        precondition(entries()[deep] == nil)
        index.changed([deep])
        precondition(entries()[deep] == one.utf8.count && entries(true)[deep] == nil)
        index.stop(watched)
        try save(main,finish)
        precondition(entries()[main] == finish.utf8.count)
        print("PASS — One identity across mirrors, stable row, linked child, late finish during a second turn, other session retained")

        // Project names are display labels, never full paths or commands.
        for invalid in ["/", "relative/folder", NSHomeDirectory(), NSHomeDirectory()+"/", "/private/..", "/" + String(repeating:"a", count:4096)] {
            precondition(AgentOrigin.projectName(invalid) == nil)
        }
        precondition(AgentOrigin.projectName("/private/SECRET/По\u{202E}иск\n/") == "Поиск")
        precondition(AgentOrigin.projectName("/" + String(repeating:"b",count:100))?.count == 96)
        for title in ["foo", "FOO — Terminal", "foo-bar | foo", "/tmp/foo/README"] {
            precondition(AgentOrigin.matches(title, project:"foo"))
        }
        for title in ["foo-bar", "foo.2", "xfoo", "foo_test", "foo3", "фfoo"] {
            precondition(!AgentOrigin.matches(title, project:"foo"))
        }
        precondition(!AgentOrigin.matches("Anything", project:""))

        let home = root.appendingPathComponent("origins")
        let codex = home.appendingPathComponent(".codex/sessions")
        let claude = home.appendingPathComponent(".claude/projects/SECRET")
        let probes = home.appendingPathComponent(".claude/sessions")
        for dir in [codex,claude,probes] { try fm.createDirectory(at:dir,withIntermediateDirectories:true) }
        func rollout(_ id:UUID) -> URL { codex.appendingPathComponent("rollout-\(id.uuidString).jsonl") }
        func meta(_ project:String,_ source:String,_ originator:String = "codex_cli") -> String {
            #"{"type":"session_meta","payload":{"source":"\#(source)","originator":"\#(originator)","cwd":"/private/SECRET/\#(project)","command":"SECRET"}}"# + "\n"
        }
        let terminal = UUID(), editor = UUID(), helper = UUID(), conversation = UUID()
        try save(rollout(session),meta("Desktop Project","vscode","Codex Desktop")+one)
        try save(rollout(terminal),meta("Terminal Project","cli")+one)
        try save(rollout(editor),meta("Editor Project","vscode")+one)
        try save(rollout(helper),header+line("helper",-2))
        let transcript = claude.appendingPathComponent("\(conversation.uuidString).jsonl")
        let stamp = (now-2).ISO8601Format(.init(includingFractionalSeconds:true))
        let message = #"{"timestamp":"\#(stamp)","type":"user","cwd":"/private/SECRET/Claude Project","message":{"content":"SECRET"}}"# + "\n"
        try save(transcript,"{}\n"+message)
        var privateScan = AgentActivityScan(home:home,codex:true,claude:true,details:true)
        let hidden = privateScan.update(files:nil,now:now)
        precondition(hidden.sessions.count == 5 && hidden.sessions.allSatisfy { $0.origin == nil })
        var compact = AgentActivityScan(home:home,codex:true,claude:true,origins:true)
        let cards = compact.update(files:nil,now:now)
        precondition(cards.sessions.count == 4 && cards.sessions.allSatisfy { $0.origin != nil && $0.parent == nil })
        compact.refreshOrigins()
        precondition(compact.update(files:[],now:now).sessions == cards.sessions)
        var tracker = AgentActivityScan(home:home,codex:true,claude:true,details:true,origins:true)
        let live = tracker.update(files:nil,now:now)
        precondition(live.codex == 3 && live.claude == 1 && live.sessions.count == 5)
        let desktop = live.sessions.first { $0.thread == session }!
        precondition(desktop.origin?.client == .desktop && desktop.origin?.project == "Desktop Project")
        precondition(live.sessions.first { $0.thread == helper }?.origin == desktop.origin)
        precondition(live.sessions.first { $0.thread == terminal }?.origin?.client == .terminal)
        precondition(live.sessions.first { $0.thread == editor }?.origin?.client == .editor)
        let chat = live.sessions.first { $0.claudeID == conversation }!
        precondition(chat.origin?.project == "Claude Project" && chat.threadURL == nil)
        precondition(!String(describing:live.sessions).contains("SECRET"))
        let question = AgentQuestion(agent:.claude,session:conversation.uuidString.lowercased(),call:"q",index:0,text:nil)
        precondition(live.sessions.filter { $0.matches(question) } == [chat])

        // Recovery after a lost stream must repopulate origins even for unchanged files.
        let recovered = tracker.update(files:nil,now:now)
        precondition(recovered.sessions.first { $0.thread == session }?.origin == desktop.origin)
        let probe = probes.appendingPathComponent("\(ProcessInfo.processInfo.processIdentifier).json")
        try save(probe,#"{"sessionId":"\#(conversation.uuidString)","status":"busy","cwd":"/SECRET/New Project"}"#)
        let probed = tracker.update(files:[probe],now:now)
        let changed = probed.sessions.first { $0.claudeID == conversation }!
        precondition(changed.origin?.project == "New Project" && changed.origin?.host == nil)
        try fm.removeItem(at:probe)
        try fm.removeItem(at:rollout(session))
        let remaining = tracker.update(files:[probe,rollout(session)],now:now)
        precondition(remaining.claude == 0 && remaining.codex == 2 && remaining.sessions.count == 2)
        precondition(remaining.sessions.first { $0.thread == terminal }?.origin?.project == "Terminal Project")
        try save(rollout(session),meta("Reopened","exec")+line("reopened",1))
        let reopened = tracker.update(files:[rollout(session)],now:now+2)
        let fresh = reopened.sessions.first { $0.thread == session }!
        precondition(fresh.origin?.project == "Reopened" && fresh.origin?.client == .terminal)
        precondition(tracker.update(files:[],now:now+AgentActivityScan.timeout+3).sessions.isEmpty)
        print("PASS — Private project labels, exact window matching, concurrent session origins, recovery and expiry")
    }
}
