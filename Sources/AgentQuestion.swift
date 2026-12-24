import Foundation

/// A local, outstanding tool request. Its text never goes to defaults, logs or notifications.
struct AgentQuestion: Equatable, Identifiable {
    let agent: Agent
    let session: String
    let call: String
    let index: Int
    let text: String?
    var permission = false
    var id: String { "\(agent.rawValue)/\(session)/\(call)/\(index)" }

    /// Only use the UUID in a Codex rollout filename, never a URL in a tool argument.
    var threadURL: URL? {
        guard agent == .codex, let uuid = UUID(uuidString: String(session.suffix(36))) else { return nil }
        return URL(string: "codex://threads/" + uuid.uuidString.lowercased())
    }

    static func displayText(_ value: String) -> String? {
        // Render as plain text. Control characters and direction overrides shouldn't
        // be able to disguise the question or displace the app's own controls.
        let clean = value.unicodeScalars.prefix(1600).map { scalar -> String in
            switch scalar.value {
            case 0...31, 127...159, 0x202A...0x202E, 0x2066...0x2069: return " "
            default: return String(scalar)
            }
        }.joined().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !clean.isEmpty else { return nil }
        return clean.count > 400 ? String(clean.prefix(399)) + "…" : clean
    }
}

/// The common path reads just the new bytes. On launch or rollover, replay at
/// most one MiB of an active turn. Retain no transcript fragments between reads.
struct AgentQuestionLog {
    private(set) var pending: [AgentQuestion] = []
    private var offset = 0
    private static let limit = 1 << 20
    private static let codexMarker = Data("request_user_input".utf8)
    private static let claudeMarker = Data("AskUserQuestion".utf8)

    mutating func read(_ file: URL, agent: Agent, size: Int, cutoff: Date, preview: Bool) {
        guard size > 0, let handle = try? FileHandle(forReadingFrom: file) else { return }
        defer { try? handle.close() }
        let start = max(size > offset ? offset : 0, size - Self.limit)
        guard (try? handle.seek(toOffset: UInt64(start))) != nil,
              let data = try? handle.read(upToCount: size - start) else { return }
        if start == 0 { pending.removeAll() }
        let marker = agent == .codex ? Self.codexMarker : Self.claudeMarker
        if pending.isEmpty && data.range(of: marker) == nil {
            // The common case is a token count, a tool result or ordinary text.
            // Keep only the offset of a partial line in case the marker is split.
            if let newline = data.lastIndex(of: 10) { offset = start + newline + 1 }
            else { offset = start }
            return
        }
        let session = file.deletingPathExtension().lastPathComponent
        let decoder = JSONDecoder()
        let fragment = start > offset || (start > 0 && size <= offset)
        offset = start
        for line in data.split(separator: 10, omittingEmptySubsequences: false) {
            if line.endIndex < data.endIndex { offset = start + line.endIndex + 1 }
            if (fragment && line.startIndex == 0) || line.isEmpty { continue }
            guard !pending.isEmpty || line.range(of: marker) != nil else { continue }
            // If a request is open, its result may consist of nothing but a call ID.
            guard let entry = try? decoder.decode(Envelope.self, from: line), !entry.ignored,
                  let time = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(entry.timestamp)) ??
                    (try? Date.ISO8601FormatStyle().parse(entry.timestamp)), time > cutoff else { continue }
            if agent == .codex {
                consumeCodex(entry, line: line, session: session, preview: preview, decoder: decoder)
            } else if agent == .claude {
                consumeClaude(entry, line: line, session: session, preview: preview, decoder: decoder)
            }
        }
    }

    private struct Envelope: Decodable {
        struct Payload: Decodable {
            let type, name, call_id, role: String?
        }
        struct Message: Decodable { let stop_reason: String? }
        let type: String
        let timestamp: String
        let subtype: String?
        let payload: Payload?
        let message: Message?
        let isMeta, isSidechain: Bool?
        var ignored: Bool { isMeta == true || isSidechain == true }
    }

    private struct Request: Decodable {
        struct Item: Decodable {
            let title, question: String?
            let isSecret, is_secret: Bool?
        }
        let questions: [Item]?
        let question: String?
    }

    private mutating func add(_ input: Request?, agent: Agent, session: String, id: String, preview: Bool) {
        guard !id.isEmpty, id.utf8.count <= 256 else { return }
        pending.removeAll { $0.call == id }
        let questions = input?.questions ?? []
        // Keep the badge for an unknown version of the schema without guessing at its contents.
        for index in 0..<min(12, max(1, questions.count)) {
            let item = questions.isEmpty ? nil : questions[index]
            let show = preview && item?.isSecret != true && item?.is_secret != true
            let value = show ? item?.question ?? item?.title ?? input?.question : nil
            pending.append(.init(agent: agent, session: session, call: id, index: index,
                                 text: value.flatMap(AgentQuestion.displayText)))
        }
        if pending.count > 24 { pending.removeFirst(pending.count - 24) }
    }

    private struct CodexCall: Decodable {
        struct Payload: Decodable { let arguments: String? }
        let payload: Payload
    }
    private struct CodexOutput: Decodable {
        struct Payload: Decodable { let output: String? }
        struct Receipt: Decodable { let accepted: Bool }
        let payload: Payload
    }
    private struct CodexReply: Decodable {
        struct Part: Decodable { let type, text: String }
        struct Payload: Decodable { let content: [Part] }
        struct Item: Decodable { let questionItemId: String }
        struct ID: Decodable {
            let tool, call: String
            let index: Int
            init(from decoder: Decoder) throws {
                var fields = try decoder.unkeyedContainer()
                tool = try fields.decode(String.self)
                call = try fields.decode(String.self)
                index = try fields.decode(Int.self)
            }
        }
        let payload: Payload
    }

    private mutating func consumeCodex(_ entry: Envelope, line: Data, session: String, preview: Bool, decoder: JSONDecoder) {
        guard let payload = entry.payload else { return }
        if entry.type == "event_msg" {
            switch payload.type {
            case "task_started", "turn_started", "turn_aborted", "task_aborted", "task_complete", "turn_complete", "shutdown_complete":
                pending.removeAll()
            default: break
            }
            return
        }
        guard entry.type == "response_item" else { return }
        switch payload.type {
        case "function_call":
            guard let name = payload.name?.split(separator: ".").last,
                  name == "request_user_input" || name == "request_user_input_async",
                  let id = payload.call_id else { return }
            var input: Request?
            if let args = try? decoder.decode(CodexCall.self, from: line).payload.arguments {
                input = try? decoder.decode(Request.self, from: Data(args.utf8))
            }
            add(input, agent: .codex, session: session, id: id, preview: preview)
        case "function_call_output":
            guard let id = payload.call_id, pending.contains(where: { $0.call == id }) else { return }
            // An async tool acknowledges delivery before the person has answered.
            if let output = try? decoder.decode(CodexOutput.self, from: line).payload.output,
               (try? decoder.decode(CodexOutput.Receipt.self, from: Data(output.utf8)))?.accepted == true { return }
            pending.removeAll { $0.call == id }
        case "message":
            let tag = "send_user_message_question_reply"
            guard !pending.isEmpty, payload.role == "user", line.range(of: Data(tag.utf8)) != nil,
                  let reply = try? decoder.decode(CodexReply.self, from: line) else { return }
            for part in reply.payload.content where part.type == "input_text" {
                let text = part.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard text.hasPrefix("<\(tag)>"), text.hasSuffix("</\(tag)>") else { continue }
                let body = text.dropFirst(tag.count + 2).dropLast(tag.count + 3)
                guard let items = try? decoder.decode([CodexReply.Item].self, from: Data(body.utf8)) else { continue }
                for item in items {
                    guard let key = try? decoder.decode(CodexReply.ID.self, from: Data(item.questionItemId.utf8)),
                          key.tool == "request_user_input_async" else { continue }
                    pending.removeAll { $0.call == key.call && $0.index == key.index }
                }
            }
        default: break
        }
    }

    private struct ClaudeLine: Decodable {
        struct Block: Decodable {
            let type: String
            let id, name, tool_use_id: String?
            let request: Request?

            enum CodingKeys: String, CodingKey { case type, id, name, tool_use_id, input }
            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                type = try values.decode(String.self, forKey: .type)
                id = try values.decodeIfPresent(String.self, forKey: .id)
                name = try values.decodeIfPresent(String.self, forKey: .name)
                tool_use_id = try values.decodeIfPresent(String.self, forKey: .tool_use_id)
                request = name == "AskUserQuestion" && type == "tool_use"
                    ? try? values.decode(Request.self, forKey: .input) : nil
            }
        }
        struct Message: Decodable { let content: [Block] }
        let message: Message
    }

    private mutating func consumeClaude(_ entry: Envelope, line: Data, session: String, preview: Bool, decoder: JSONDecoder) {
        if entry.type == "system", entry.subtype == "turn_duration" { pending.removeAll(); return }
        if entry.type == "assistant", let stop = entry.message?.stop_reason,
           stop != "tool_use", stop != "pause_turn" { pending.removeAll(); return }
        guard entry.type == "assistant" || entry.type == "user",
              let content = try? decoder.decode(ClaudeLine.self, from: line).message.content else { return }
        for block in content {
            if entry.type == "assistant", block.type == "tool_use", block.name == "AskUserQuestion", let id = block.id {
                add(block.request, agent: .claude, session: session, id: id, preview: preview)
            } else if entry.type == "user", block.type == "tool_result", let id = block.tool_use_id {
                pending.removeAll { $0.call == id }
            }
        }
    }
}
