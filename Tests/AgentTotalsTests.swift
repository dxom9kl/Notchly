import Foundation

@main
struct AgentTotalsTests {
    static func main() throws {
        let date = Date(timeIntervalSince1970:1_709_208_000)
        let stamp = date.ISO8601Format()
        var totals = AgentTotals(at:date),cursor = AgentTotals.Cursor()
        let log = """
        {"type":"turn_context","timestamp":"\(stamp)","payload":{"model":"gpt-5-example"}}
        {"type":"event_msg","timestamp":"\(stamp)","payload":{"type":"token_count","info":{"last_token_usage":{"total_tokens":21},"total_token_usage":{"total_tokens":345}}}}
        {"type":"event_msg","timestamp":"\(stamp)","payload":{"type":"token_count","info":{"last_token_usage":{"total_tokens":21},"total_token_usage":{"total_tokens":345}}}}
        {"type":"event_msg","timestamp":"\(stamp)","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":365}}}}
        """
        totals.append(Data(log.utf8),codex:true,cursor:&cursor)
        precondition(totals.days.count == 30 && totals.days.last?.codex == 41)
        let answer = """
        {"type":"assistant","timestamp":"\(stamp)","message":{"id":"abc","model":"claude-example","usage":{"input_tokens":5,"output_tokens":8,"cache_read_input_tokens":12}}}
        {"type":"assistant","timestamp":"\(stamp)","message":{"id":"abc","usage":{"input_tokens":5,"output_tokens":8}}}
        {"type":"user","timestamp":"\(stamp)","message":{"id":"def","usage":{"input_tokens":99}}}
        """
        totals.append(Data(answer.utf8),codex:false,cursor:&cursor)
        precondition(totals.days.last?.claude == 25 && totals.total == 66)
        totals.append(Data(log.utf8),codex:true,cursor:&cursor)
        totals.append(Data(answer.utf8),codex:false,cursor:&cursor)
        precondition(totals.total == 66 && totals.days.last?.reported == true)
        precondition(totals.days.last?.models == ["gpt-5-example":41,"claude-example":25])
        precondition(totals.days.last?.unclassified == 0)
        for raw in ["example@example.org","/tmp/example","message","gpt-unsafe/path","claude-other\nrow"] {
            precondition(AgentTotals.model(raw,codex:true) == nil && AgentTotals.model(raw,codex:false) == nil)
        }
        precondition(totals.days.filter(\.reported).count == 1)
        var timezone = Calendar(identifier:.gregorian)
        timezone.timeZone = TimeZone(identifier:"America/New_York")!
        let pivot = try Date.ISO8601FormatStyle().parse("2026-03-09T04:05:00Z")
        var dst = AgentTotals(at:pivot,calendar:timezone),measurements = AgentTotals.Cursor()
        let markers = """
        {"type":"event_msg","timestamp":"2026-03-09T03:59:59Z","payload":{"type":"token_count","info":{"last_token_usage":{"total_tokens":0}}}}
        {"type":"event_msg","timestamp":"2026-03-09T04:00:01Z","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":20,"output_tokens":5}}}}
        {"type":"assistant","timestamp":"2026-03-08T04:00:00Z","message":{"usage":{}}}
        """
        for _ in 0..<3 {
            for codex in [true,false] {
                dst.append(Data(markers.utf8),codex:codex,cursor:&measurements,calendar:timezone)
            }
        }
        let tail = Array(dst.days.suffix(3))
        precondition(tail[0].reported == false && tail[1].reported && tail[1].total == 0)
        precondition(dst.total == 25 && tail[2].total == 25 && tail[2].unclassified == 25)
        precondition(tail[2].date.timeIntervalSince(tail[1].date) == 23*3600)
        var july = Calendar(identifier:.gregorian)
        july.timeZone = TimeZone(secondsFromGMT:0)!
        let last = try Date.ISO8601FormatStyle().parse("2026-07-31T22:30:00Z")
        var month = AgentTotals(at:last,calendar:july)
        precondition(month.days.count == 30 && month.extra != nil && month.month == nil)
        var unique = AgentTotals.Cursor()
        let records = """
        {"type":"assistant","timestamp":"2026-07-01T05:00:00Z","message":{"id":"a","usage":{"output_tokens":17}}}
        {"type":"assistant","timestamp":"2026-07-01T05:00:00Z","message":{"id":"a","usage":{"output_tokens":17}}}
        {"type":"assistant","timestamp":"2026-07-31T04:00:00Z","message":{"id":"b","usage":{"output_tokens":25}}}
        """
        month.append(Data(records.utf8),codex:false,cursor:&unique,calendar:july)
        month.calculatedMonth = true
        precondition(month.days.count == 30 && month.total == 25 && month.month == .init(tokens:42,responses:2,reported:true))
        let goals = AgentTotals.Budget(["monthly.tokens":"40","monthly.responses":"5","monthly.credits":"0"])
        precondition(goals[.tokens] == 40 && goals[.credits] == 0)
        precondition(goals.status(.tokens,month:month.month!)?.left == 0)
        precondition(goals.status(.tokens,month:month.month!)?.excess == 2)
        precondition(goals.status(.responses,month:month.month!)?.left == 3)
        precondition(goals.status(.credits,month:month.month!) == nil)
        precondition(goals.status(.responses,month:.init()) == nil)
        precondition(AgentTotals.Budget.digits(" 24 000 ") == "24000")
        for value in ["0","-1","34.5","9223372036854775808","ab",""] {
            precondition(AgentTotals.Budget(["monthly.tokens":value])[.tokens] == nil)
        }
        var august = AgentTotals(at:last+86400,calendar:july)
        august.restoreHistory(from:month)
        precondition(august.month?.reported == false && august.total == 25)
        var missing = AgentTotals(at:last+86400*3,calendar:july)
        missing.restoreHistory(from:month)
        precondition(missing.month == nil)
        let mgr = FileManager.default
        let home = mgr.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? mgr.removeItem(at:home) }
        for (path,events) in [(".codex/sessions",log),(".claude/projects",answer)] {
            let dir = home.appendingPathComponent(path)
            try mgr.createDirectory(at:dir,withIntermediateDirectories:true)
            for i in 0..<3 { try Data(events.utf8).write(to:dir.appendingPathComponent("\(i).jsonl")) }
        }
        for (codex,claude,expected) in [(false,false,0),(false,true,25),(true,false,41),(true,true,66)] {
            let summary = AgentTotals.read(home:home,at:date,days:30,includeCodex:codex,includeClaude:claude)
            precondition(summary.total == expected && !summary.partial && summary.month != nil)
        }
        print("PASS — 30 days of counters, replayed chunks, duplicate files, source selection, spring DST, reported zero vs missing")
    }
}
