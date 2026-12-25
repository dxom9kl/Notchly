import Foundation

@main
struct AgentHookTests {
    static func main() throws {
        let now = Date()
        var box = AgentInbox()
        let all = Set(AgentClient.allCases.map(\.rawValue))
        let privateText = "sample-not-for-relay"
        let input = #"{"sessionId":"session-name","conversation_id":"conversation-name","conversationId":"another-id","generation_id":"turn-A","prompt":"sample-not-for-relay","status":"completed","stopReason":"end_turn","cwd":"/tmp/private-path"}"#
        func command(_ app:AgentClient,_ index:Int,_ second:Int = 0,_ body:String? = nil) -> AgentHook? {
            AgentHook.parse(Data((body ?? input).utf8),client:app,event:app.events[index],now:now+Double(second))
        }
        precondition(!box.receive(command(.copilot,0)!,now:now) && box.sessions.isEmpty)
        box.enable(all)
        for provider in AgentClient.allCases {
            let config = provider.snippet(executable:"/Users/Some One's/Notchly Preview.app/Contents/MacOS/Notchly")!
            let root = try JSONSerialization.jsonObject(with:Data(config.utf8)) as! [String:Any]
            let map = root[provider == .antigravity ? "notchly":"hooks"] as! [String:Any]
            precondition(Set(map.keys) == Set(provider.events))
            precondition(!config.contains("PreToolUse") && !config.contains("permissionDecision"))
            precondition(config.contains(AgentHook.flag+" "+provider.rawValue))
            let packet = command(provider,0)!
            let json = String(decoding:try JSONEncoder().encode(packet),as:UTF8.self)
            for text in ["session-name","turn-A","conversation-name","another-id","prompt",privateText,"private-path"] {
                precondition(!json.contains(text))
            }
            precondition(!box.receive(packet,now:now))
            precondition(!box.receive(packet,now:now))
            precondition(command(provider,0,0,"{}") == nil)
            precondition(AgentHook.parse(Data(input.utf8),client:provider,event:"not-an-event",now:now) == nil)
            precondition(provider.snippet(executable:"noslash") == nil)
        }
        precondition(box.sessions.count == 4)
        let recent = command(.cursor,0,1,input.replacingOccurrences(of:"turn-A",with:"turn-B"))!
        box.receive(recent,now:now+1)
        precondition(!box.receive(command(.cursor,1,2)!,now:now+2) && box.sessions.count == 4)
        precondition(!box.receive(command(.cursor,1,3,input.replacingOccurrences(of:"turn-A",with:"turn-B").replacingOccurrences(of:"completed",with:"aborted"))!,now:now+3))
        precondition(box.sessions.count == 3)
        for app in [AgentClient.copilot,.antigravity,.grok] {
            precondition(box.receive(command(app,1,3)!,now:now+3))
            precondition(!box.receive(command(app,1,3)!,now:now+3))
            box.receive(command(app,0,1)!,now:now+3)
        }
        precondition(box.expires == nil)
        box.receive(command(.copilot,0,4)!,now:now+4)
        box.receive(command(.cursor,0,5)!,now:now+5)
        box.enable(["copilot"])
        precondition(box.sessions.count == 1)
        box.expire(now+1810)
        precondition(box.sessions.isEmpty)
        box.receive(command(.copilot,0,1)!,now:now+120)
        precondition(box.sessions.isEmpty)
        precondition(command(.grok,0,0,String(repeating:"x",count:AgentHook.capacity+1)) == nil)
        for n in 1...90 {
            box.receive(command(.copilot,0,0,input.replacingOccurrences(of:"session-name",with:"case-\(n)"))!,now:now)
        }
        precondition(box.sessions.count == 64)
        print("PASS — four hook formats, payload minimization, opt-in, expiry, bounded sessions, no decision or repeated finish")
    }
}
