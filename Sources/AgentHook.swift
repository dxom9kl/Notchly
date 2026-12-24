import Foundation
import CryptoKit

/// These observers can only publish short-lived status. They have no
/// response channel, no tool callbacks, no shell or network connection.
enum AgentClient:String,CaseIterable,Identifiable,Codable,Sendable {
    case cursor, copilot, antigravity, grok
    var id:String { rawValue }
    var name:String {
        switch self {
        case .cursor:"Cursor"
        case .copilot:"Copilot CLI"
        case .antigravity:"Antigravity"
        case .grok:"Grok CLI"
        }
    }
    var symbol:String {
        switch self {
        case .cursor:"cursorarrow.rays"
        case .copilot:"chevron.left.forwardslash.chevron.right"
        case .antigravity:"mountain.2.fill"
        case .grok:"circle.slash"
        }
    }
    var settings:String {
        switch self {
        case .cursor:"~/.cursor/hooks.json"
        case .copilot:"~/.copilot/hooks/notchly.json"
        case .antigravity:"~/.gemini/config/hooks.json"
        case .grok:"~/.grok/hooks/notchly.json"
        }
    }
    var reference:String {
        switch self {
        case .cursor:"https://cursor.com/docs/agent/hooks"
        case .copilot:"https://docs.github.com/en/copilot/reference/hooks-configuration"
        case .antigravity:"https://antigravity.google/docs/hooks/"
        case .grok:"https://docs.grok.com/build/features/hooks"
        }
    }
    var events:[String] {
        switch self {
        case .cursor:["beforeSubmitPrompt","stop","sessionEnd"]
        case .copilot:["userPromptSubmitted","agentStop","sessionEnd"]
        case .antigravity:["PreInvocation","Stop"]
        case .grok:["UserPromptSubmit","Stop","StopFailure","SessionEnd"]
        }
    }

    /// A snippet for the settings preview only. Notchly never installs it,
    /// reads existing config files or executes a command contained in one.
    func snippet(executable:String) -> String? {
        guard executable.hasPrefix("/"),!executable.contains("\n"),!executable.contains("\r") else { return nil }
        let file = "'" + executable.replacingOccurrences(of:"'",with:"'\\''") + "'"
        var handlers = [String:Any]()
        for name in events {
            let cmd = "\(file) \(AgentHook.flag) \(rawValue) \(name)"
            let basic:[String:Any] = ["type":"command","command":cmd]
            switch self {
            case .cursor: handlers[name] = [["command":cmd]]
            case .copilot: handlers[name] = [["type":"command","bash":cmd,"timeoutSec":2]]
            case .antigravity: handlers[name] = [basic]
            case .grok: handlers[name] = [["hooks":[basic.merging(["timeout":2]) { a,_ in a }]]]
            }
        }
        let document:[String:Any]
        switch self {
        case .antigravity: document = ["notchly":handlers]
        case .grok: document = ["hooks":handlers]
        case .copilot,.cursor:document = ["hooks":handlers,"version":1]
        }
        guard let data = try? JSONSerialization.data(withJSONObject:document,options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]) else { return nil }
        return String(data:data,encoding:.utf8)
    }
}

struct AgentHook:Equatable,Codable,Sendable {
    static let flag = "--agent-event"
    static let capacity = 1 << 20
    static let topic = Notification.Name((Bundle.main.bundleIdentifier ?? "Notchly.tests") + ".agent-events.v1")
    enum Action:String,Codable,Sendable { case running,done,stopped }
    let client:AgentClient
    let key:String
    let turn:String?
    let action:Action
    let at:Date

    private struct Fields:Decodable {
        let conversation_id,session_id,sessionId,conversationId,generation_id:String?
        let hook_event_name,hookEventName,status,stopReason:String?
    }

    private static func opaque(_ id:String?) -> String? {
        guard let id,!id.isEmpty,id.utf8.count <= 256 else { return nil }
        return SHA256.hash(data:Data(id.utf8)).prefix(16).map { String(format:"%02x",$0) }.joined()
    }
    static func parse(_ data:Data,client:AgentClient,event:String,now:Date) -> Self? {
        guard data.count <= capacity,client.events.contains(event),
              let fields = try? JSONDecoder().decode(Fields.self,from:data) else { return nil }
        let name = fields.hook_event_name ?? fields.hookEventName
        if let name,name != event { return nil }
        let session:String?
        switch client {
        case .cursor:session = fields.conversation_id ?? fields.session_id
        case .copilot,.grok:session = fields.sessionId ?? fields.session_id
        case .antigravity:session = fields.conversationId
        }
        guard let key = opaque(session) else { return nil }
        let phase:Action
        switch event {
        case "beforeSubmitPrompt","PreInvocation","UserPromptSubmit","userPromptSubmitted":phase = .running
        case "stop": phase = fields.status == "completed" ? .done:.stopped
        case "agentStop":phase = fields.stopReason == "end_turn" ? .done:.stopped
        case "Stop":
            let failed = ["error","failed","canceled","cancelled","aborted"].contains(fields.status ?? "")
            phase = failed ? .stopped:.done
        default:phase = .stopped
        }
        return .init(client:client,key:key,turn:opaque(fields.generation_id),action:phase,at:now)
    }

    static func run(_ args:[String]) {
        // All hooks are informational. Do not return an allow/deny decision,
        // a new message, or any part of the input payload to the host.
        guard args.count == 2,let client = AgentClient(rawValue:args[0]),client.events.contains(args[1]) else { return }
        let now = Date()
        var input = Data()
        while input.count <= capacity {
            guard let part = try? FileHandle.standardInput.read(upToCount:65_536),!part.isEmpty else { break }
            input.append(part)
        }
        guard let packet = parse(input,client:client,event:args[1],now:now),
              let data = try? JSONEncoder().encode(packet) else { return }
        DistributedNotificationCenter.default().postNotificationName(topic,object:nil,userInfo:["event":data],deliverImmediately:true)
    }
}

/// Each client and session has its own lifetime. Broadcasts can affect only
/// these temporary indicators, never URL routing, permissions or settings.
struct AgentInbox {
    struct Run:Identifiable,Equatable {
        let id:Int
        let signal:AgentHook
    }
    private var allowed:Set<String> = []
    private var items:[String:Run] = [:]
    private var latest:[String:Date] = [:]
    private var sequence = 0
    static let timeout:TimeInterval = 1800
    var sessions:[Run] { items.values.sorted { $0.id < $1.id } }
    var expires:Date? { items.values.map(\.signal.at).min()?.addingTimeInterval(Self.timeout) }
    mutating func enable(_ clients:Set<String>) {
        allowed = clients
        items = items.filter { allowed.contains($0.value.signal.client.rawValue) }
        if clients.isEmpty { latest = [:] }
    }
    mutating func expire(_ now:Date) {
        items = items.filter { $0.value.signal.at > now-Self.timeout }
        latest = latest.filter { $0.value > now-30 }
    }
    @discardableResult
    mutating func receive(_ event:AgentHook,now:Date) -> Bool {
        guard allowed.contains(event.client.rawValue),abs(event.at.timeIntervalSince(now)) < 15,
              Self.valid(event.key),event.turn.map(Self.valid) ?? true else { return false }
        expire(now)
        let key = event.client.rawValue+":"+event.key
        let old = items[key]
        guard (latest[key] ?? old?.signal.at ?? .distantPast) < event.at else { return false }
        if event.action == .running {
            guard old != nil || items.count < 64 else { return false }
            if old == nil { sequence += 1 }
            items[key] = Run(id:old?.id ?? sequence,signal:event)
            latest[key] = event.at
            return false
        }
        guard let old,event.turn == nil || old.signal.turn == nil || old.signal.turn == event.turn else { return false }
        items[key] = nil
        latest[key] = event.at
        return event.action == .done
    }
    private static func valid(_ key:String) -> Bool {
        key.utf8.count == 32 && key.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}
