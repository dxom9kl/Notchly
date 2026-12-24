import Foundation

/// Reads counters in local session events on demand. Titles, file paths and
/// conversation content never enter the data model or a cache on disk.
struct AgentTotals: Equatable,Sendable {
    struct Day: Identifiable,Equatable,Sendable {
        let date:Date
        var codex = 0
        var claude = 0
        var responses = 0
        var codexReported = false
        var claudeReported = false
        var models:[String:Int] = [:]
        var unclassified:Int { max(0,total-models.values.reduce(0,+)) }
        var reported:Bool { codexReported || claudeReported }
        var id:Date { date }
        var total:Int { codex + claude }
    }
    var days:[Day]
    // A rolling chart has 30 columns. On the 31st the first of the month
    // still belongs to the budget, but not to the chart.
    var extra:Day?
    let monthStart:Date
    struct Budget:Equatable {
        enum Unit:String,CaseIterable {
            case tokens, responses, credits
            var key:String { "monthly."+rawValue }
        }
        static func digits(_ input:String) -> String {
            String(input.lazy.filter { $0.isASCII && $0.isNumber }.prefix(12))
        }
        private var values:[String:String]
        init(_ values:[String:String]) { self.values = values }
        subscript(unit:Unit) -> Int? {
            guard let value = values[unit.key],!value.isEmpty,value.count <= 12,
                  Self.digits(value) == value,let count = Int(value),
                  count > 0 || (unit == .credits && count == 0) else { return nil }
            return count
        }
        struct Status:Equatable {
            let used:Int
            let limit:Int
            var fraction:Double { min(1,Double(used)/Double(max(1,limit))) }
            var left:Int { max(0,limit-used) }
            var excess:Int { max(0,used-limit) }
        }
        func status(_ unit:Unit,month:Month) -> Status? {
            guard month.reported,unit != .credits,let limit = self[unit] else { return nil }
            return .init(used:max(0,unit == .tokens ? month.tokens:month.responses),limit:limit)
        }
    }
    var calculatedMonth = false
    var partial = false
    struct Month:Equatable {
        var tokens = 0
        var responses = 0
        var reported = false
    }
    var month:Month? {
        guard calculatedMonth else { return nil }
        return (days+[extra].compactMap { $0 }).filter { $0.date >= monthStart }.reduce(into:Month()) { summary,day in
            summary.tokens += day.total
            summary.responses += day.responses
            summary.reported = summary.reported || day.reported
        }
    }
    mutating func restoreHistory(from previous:Self) {
        var old = Dictionary(uniqueKeysWithValues:previous.days.map { ($0.date,$0) })
        if let earlier = previous.extra { old[earlier.date] = earlier }
        for i in days.indices.dropLast() {
            if let known = old[days[i].date] { days[i] = known }
        }
        if let earlier = extra,let known = old[earlier.date] { extra = known }
        // A gap (e.g. after travel or several days asleep) requires a fresh
        // calculation instead of claiming the entire month was counted.
        calculatedMonth = previous.calculatedMonth && days.dropLast().allSatisfy {
            $0.date < monthStart || old[$0.date] != nil
        } && (extra.map { old[$0.date] != nil } ?? true)
        partial = partial || previous.partial
    }
    var total:Int { days.reduce(0) { $0+$1.total } }
    init(at now:Date,calendar:Calendar = .current) {
        monthStart = calendar.dateInterval(of:.month,for:now)?.start ?? calendar.startOfDay(for:now)
        days = (-29...0).compactMap { offset in
            calendar.date(byAdding:.day,value:offset,to:calendar.startOfDay(for:now)).map { Day(date:$0) }
        }
        if let start = days.first?.date,monthStart < start { extra = Day(date:monthStart) }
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
            if date == extra?.date {
                if codex { extra?.codex += amount;extra?.codexReported = true }
                else { extra?.claude += amount;extra?.claudeReported = true }
                if amount > 0 { extra?.responses += 1 }
                continue
            }
            guard let i = days.lastIndex(where: { $0.date == date }) else { continue }
            if amount > 0 { days[i].responses += 1 }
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
        result.calculatedMonth = count >= 30
        let windowStart = result.days.suffix(max(1,count)).first?.date ?? now
        let start = result.calculatedMonth ? min(windowStart,result.monthStart):windowStart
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
                guard let data = try? file.read(upToCount:limit) else { result.partial = true; continue }
                counters.previous = nil
                counters.model = nil
                counters.samples.removeAll(keepingCapacity:true)
                result.append(data,codex:codex,cursor:&counters)
            }
        }
        // The files of today also have entries from before, but only some of them. Half a day looks like a real number.
        if !result.calculatedMonth {
            for i in result.days.indices.dropLast(max(1,count)) { result.days[i] = Day(date:result.days[i].date) }
            result.extra = result.extra.map { Day(date:$0.date) }
        }
        return result
    }
}
