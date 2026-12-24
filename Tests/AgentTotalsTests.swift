import Foundation

@main
struct AgentTotalsTests {
    static func main() {
        let date = Date(timeIntervalSince1970:1_709_208_000)
        let stamp = date.ISO8601Format()
        var totals = AgentTotals(at:date),cursor = AgentTotals.Cursor()
        let log = """
        {"type":"event_msg","timestamp":"\(stamp)","payload":{"type":"token_count","info":{"last_token_usage":{"total_tokens":21},"total_token_usage":{"total_tokens":345}}}}
        {"type":"event_msg","timestamp":"\(stamp)","payload":{"type":"token_count","info":{"last_token_usage":{"total_tokens":21},"total_token_usage":{"total_tokens":345}}}}
        {"type":"event_msg","timestamp":"\(stamp)","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":365}}}}
        """
        totals.append(Data(log.utf8),codex:true,cursor:&cursor)
        precondition(totals.days.count == 30 && totals.days.last?.codex == 41)
        let answer = """
        {"type":"assistant","timestamp":"\(stamp)","message":{"id":"abc","usage":{"input_tokens":5,"output_tokens":8,"cache_read_input_tokens":12}}}
        {"type":"assistant","timestamp":"\(stamp)","message":{"id":"abc","usage":{"input_tokens":5,"output_tokens":8}}}
        {"type":"user","timestamp":"\(stamp)","message":{"id":"def","usage":{"input_tokens":99}}}
        """
        totals.append(Data(answer.utf8),codex:false,cursor:&cursor)
        precondition(totals.days.last?.claude == 25 && totals.total == 66)
        print("Agent totals, repeated usage events and ignored non-usage messages passed")
    }
}
