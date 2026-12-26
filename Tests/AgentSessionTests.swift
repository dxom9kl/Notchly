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
    }
}
