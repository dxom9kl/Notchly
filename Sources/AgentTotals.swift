import Foundation

/// Reads counters in local session events on demand. Titles, file paths and
/// conversation content never enter the data model or a cache on disk.
struct AgentTotals: Equatable,Sendable {
    struct Day: Identifiable,Equatable,Sendable {
        let date:Date
        var codex = 0
        var claude = 0
        var codexReported = false
        var claudeReported = false
        var models:[String:Int] = [:]
        var unclassified:Int { max(0,total-models.values.reduce(0,+)) }
        var reported:Bool { codexReported || claudeReported }
        var id:Date { date }
        var total:Int { codex + claude }
    }
    var days:[Day]
    var partial = false
    var total:Int { days.reduce(0) { $0+$1.total } }
    init(at now:Date,calendar:Calendar = .current) {
        days = (-29...0).compactMap { offset in
            calendar.date(byAdding:.day,value:offset,to:calendar.startOfDay(for:now)).map { Day(date:$0) }
        }
    }

    private struct Record:Decodable {
        struct Count: Decodable {
            let input_tokens, output_tokens, total_tokens: Int?
            let cache_creation_input_tokens, cache_read_input_tokens: Int?
            var tokens:Int? {
                guard [input_tokens,output_tokens,total_tokens,cache_creation_input_tokens,cache_read_input_tokens].contains(where:{ ($0 ?? -1) >= 0 }) else { return nil }
                func count(_ value:Int?) -> Int { max(0,min(1_000_000_000,value ?? 0)) }
                guard total_tokens == nil else { return count(total_tokens) }
                return count(input_tokens)+count(output_tokens)+count(cache_creation_input_tokens)+count(cache_read_input_tokens)
            }
        }
        struct Payload:Decodable {
            let type,model:String?
            struct Info:Decodable { let total_token_usage,last_token_usage:Count? }
            let info:Info?
        }
        struct Message:Decodable { let id,model:String?; let usage:Count? }
        let type,timestamp:String
        let payload:Payload?
        let message:Message?
    }
    struct Cursor {
        struct Event:Hashable {
            let time:Date
            let total:Int?
            let last:Int?
        }
        var samples = Set<Event>()
        var unique = Set<Event>()
        var anonymous = Set<Event>()
        var previous:Int?
        var model:String?
        var responses = Set<String>()
    }

    // Keep only a model identifier from structured metadata. No free text,
    // paths, e-mail addresses or model names supplied by a tool result.
    static func model(_ raw:String?,codex:Bool) -> String? {
        guard let slug = raw?.lowercased(),(2...64).contains(slug.utf8.count),
              slug.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || [45,46,95].contains($0) })
        else { return nil }
        let prefixes = codex ? ["gpt-","o1","o3","o4","codex-"]:["claude-"]
        return prefixes.contains(where:slug.hasPrefix) ? slug:nil
    }

    mutating func append(_ data:Data,codex:Bool,cursor:inout Cursor,calendar:Calendar = .current) {
        let find = Data((codex ? "\"token_count\"":"\"usage\"").utf8)
        let context = Data("\"turn_context\"".utf8)
        let decoder = JSONDecoder()
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds:true),plain = Date.ISO8601FormatStyle()
        for row in data.split(separator:10) {
            if Task.isCancelled { return }
            guard row.count < 1_000_000,row.range(of:find) != nil || (codex && row.range(of:context) != nil),
                  let event = try? decoder.decode(Record.self,from:row),
                  let time = (try? fractional.parse(event.timestamp)) ?? (try? plain.parse(event.timestamp)) else { continue }
            if codex && event.type == "turn_context" {
                cursor.model = Self.model(event.payload?.model,codex:true)
                continue
            }
            let amount:Int
            if codex {
                guard event.type == "event_msg",event.payload?.type == "token_count",let info = event.payload?.info else { continue }
                let last = info.last_token_usage?.tokens
                let cumulative = info.total_token_usage?.total_tokens.flatMap { $0 >= 0 ? $0:nil }
                guard cumulative != nil || last != nil else { continue }
                // Paths may overlap (e.g. a fork). Do not replay a reset or
                // a previous month of history when a chunk arrives twice.
                let key = Cursor.Event(time:time,total:cumulative,last:last)
                guard cursor.samples.insert(key).inserted else { continue }
                if let cumulative {
                    let old = cursor.previous
                    cursor.previous = cumulative
                    if let old,cumulative == old { continue }
                    if let old,cumulative > old { amount = min(1_000_000_000,cumulative-old) }
                    else if let last { amount = last }
                    else if cumulative == 0 { amount = 0 }
                    else { partial = true; continue }
                } else if let last { amount = last }
                else { continue }
                guard cursor.unique.insert(key).inserted else { continue }
            } else {
                guard event.type == "assistant",let count = event.message?.usage?.tokens else { continue }
                if let id = event.message?.id,!id.isEmpty,id.utf8.count <= 512 {
                    if !cursor.responses.insert(id).inserted { continue }
                } else {
                    let key = Cursor.Event(time:time,total:nil,last:count)
                    guard cursor.anonymous.insert(key).inserted else { continue }
                }
                amount = count
            }
            let date = calendar.startOfDay(for:time)
            guard let i = days.lastIndex(where: { $0.date == date }) else { continue }
            let model = codex ? (Self.model(event.payload?.model,codex:true) ?? cursor.model):Self.model(event.message?.model,codex:false)
            if let model,days[i].models[model] != nil || days[i].models.count < 50 {
                days[i].models[model,default:0] += amount
            }
            if codex { days[i].codex += amount; days[i].codexReported = true }
            else { days[i].claude += amount; days[i].claudeReported = true }
        }
    }

    static func read(home:URL,at now:Date,days count:Int,includeCodex:Bool,includeClaude:Bool) -> AgentTotals {
        var result = Self(at:now)
        let start = result.days.suffix(max(1,count)).first?.date ?? now
        let files = FileManager.default
        var budget = count == 1 ? 40<<20:256<<20
        for (codex,key) in [(true,".codex/sessions"),(false,".claude/projects")] {
            guard codex ? includeCodex:includeClaude else { continue }
            let root = home.appendingPathComponent(key)
            let keys:[URLResourceKey] = [.contentModificationDateKey,.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]
            guard let iterator = files.enumerator(at:root,includingPropertiesForKeys:keys,
                                                  options:[.skipsHiddenFiles,.skipsPackageDescendants]) else { continue }
            var candidates = [(URL,Date,Int)]()
            for case let path as URL in iterator {
                if Task.isCancelled { return result }
                guard path.pathExtension == "jsonl",let props = try? path.resourceValues(forKeys:Set(keys)),
                      props.isRegularFile == true,props.isSymbolicLink != true,
                      let stamp = props.contentModificationDate,stamp >= start,let size = props.fileSize,size > 0 else { continue }
                candidates.append((path,stamp,size))
            }
            var counters = Cursor()
            for (path,_,size) in candidates.sorted(by:{ $0.1 > $1.1 }) {
                if Task.isCancelled { return result }
                guard budget > 0 else { result.partial = true; break }
                guard let file = try? FileHandle(forReadingFrom:path) else { result.partial = true; continue }
                defer { try? file.close() }
                let limit = min(size,budget,24<<20)
                budget -= limit
                if size > limit { result.partial = true; try? file.seek(toOffset:UInt64(size-limit)) }
                guard let data = try? file.read(upToCount:limit) else { continue }
                counters.previous = nil
                counters.model = nil
                counters.samples.removeAll(keepingCapacity:true)
                result.append(data,codex:codex,cursor:&counters)
            }
        }
        return result
    }
}
