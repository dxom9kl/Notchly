import Foundation

/// Reads counters in local session events on demand. Titles, file paths and
/// conversation content never enter the data model or a cache on disk.
struct AgentTotals: Equatable,Sendable {
    struct Day: Identifiable,Equatable,Sendable {
        let date:Date
        var codex = 0
        var claude = 0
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
            var tokens:Int {
                func count(_ value:Int?) -> Int { max(0,min(1_000_000_000,value ?? 0)) }
                guard total_tokens == nil else { return count(total_tokens) }
                return count(input_tokens)+count(output_tokens)+count(cache_creation_input_tokens)+count(cache_read_input_tokens)
            }
        }
        struct Payload:Decodable {
            let type:String?
            struct Info:Decodable { let total_token_usage,last_token_usage:Count? }
            let info:Info?
        }
        struct Message:Decodable { let id:String?; let usage:Count? }
        let type,timestamp:String
        let payload:Payload?
        let message:Message?
    }
    struct Cursor {
        var previous:Int?
        var responses = Set<String>()
    }

    mutating func append(_ data:Data,codex:Bool,cursor:inout Cursor,calendar:Calendar = .current) {
        let find = Data((codex ? "\"token_count\"":"\"usage\"").utf8)
        let decoder = JSONDecoder()
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds:true),plain = Date.ISO8601FormatStyle()
        for row in data.split(separator:10) {
            if Task.isCancelled { return }
            guard row.count < 1_000_000,row.range(of:find) != nil,let event = try? decoder.decode(Record.self,from:row),
                  let time = (try? fractional.parse(event.timestamp)) ?? (try? plain.parse(event.timestamp)) else { continue }
            let amount:Int
            if codex {
                guard event.payload?.type == "token_count",let info = event.payload?.info else { continue }
                if let cumulative = info.total_token_usage?.total_tokens,cumulative >= 0 {
                    let old = cursor.previous; cursor.previous = cumulative
                    if let old,cumulative == old { continue }
                    let delta = old.flatMap { cumulative >= $0 ? min(1_000_000_000,cumulative-$0):nil }
                    amount = delta ?? info.last_token_usage?.tokens ?? 0
                } else { amount = info.last_token_usage?.tokens ?? 0 }
            } else {
                guard event.type == "assistant",let usage = event.message?.usage else { continue }
                if let id = event.message?.id, !cursor.responses.insert(id).inserted { continue }
                amount = usage.tokens
            }
            let date = calendar.startOfDay(for:time)
            guard let i = days.lastIndex(where: { $0.date == date }) else { continue }
            if codex { days[i].codex += amount } else { days[i].claude += amount }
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
                      let stamp = props.contentModificationDate,stamp >= start,let size = props.fileSize else { continue }
                candidates.append((path,stamp,size))
            }
            var responses = Set<String>()
            for (path,_,size) in candidates.sorted(by:{ $0.1 > $1.1 }) {
                if Task.isCancelled { return result }
                guard budget > 0 else { result.partial = true; break }
                guard let file = try? FileHandle(forReadingFrom:path) else { result.partial = true; continue }
                defer { try? file.close() }
                let limit = min(size,budget,24<<20)
                budget -= limit
                if size > limit { result.partial = true; try? file.seek(toOffset:UInt64(size-limit)) }
                guard let data = try? file.read(upToCount:limit) else { continue }
                var cursor = Cursor()
                if !codex { swap(&cursor.responses,&responses) }
                result.append(data,codex:codex,cursor:&cursor)
                if !codex { swap(&cursor.responses,&responses) }
            }
        }
        return result
    }
}
