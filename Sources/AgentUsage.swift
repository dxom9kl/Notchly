import Foundation

/// An AI agent, or a service that agents run on.
enum Agent: String, CaseIterable, Codable, Identifiable {
    // Raw values are the stable names in saved settings and in the Keychain.
    case claude, codex, deepseek, kimi, minimax, openrouter

    var id: String { rawValue }
    var name: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .deepseek: "DeepSeek"
        case .kimi: "Kimi"
        case .minimax: "MiniMax"
        case .openrouter: "OpenRouter"
        }
    }
    /// Claude and Codex leave their numbers on this Mac. The others tell them to whoever has the API key.
    var needsKey: Bool { self != .claude && self != .codex }
}

/// How much of a plan is used up, or how much money is left.
struct AgentUsage: Equatable {
    /// A limit that fills up and then starts again, such as the five hours of Codex.
    struct Window: Equatable, Identifiable {
        let minutes: Int
        /// From 0 to 1, as the agent reported it.
        var share: Double
        var resets: Date?
        var id: Int { minutes }

        /// Nothing is used after the reset, even if the agent has been quiet since then.
        func used(at now: Date) -> Double { resets.map { $0 <= now } == true ? 0 : share }
        func remaining(at now: Date) -> Double { min(1, max(0, 1 - used(at: now))) }
    }
    struct Money: Equatable {
        let left: Double
        /// A code such as USD.
        let currency: String
    }

    var windows: [Window] = []
    var money: Money?
    /// When the agent reported this.
    var seen: Date

    static let fiveHours = 300, week = 10_080

    /// When space allows only one number, show the constraint closest to exhaustion.
    static func limiting(_ windows: [Window], at now: Date) -> Window? {
        windows.min { ($0.remaining(at: now), $0.minutes) < ($1.remaining(at: now), $1.minutes) }
    }

    /// Every session of Claude Code repeats what it heard last, so an idle one can bring old numbers back.
    /// Before the reset a share only grows, and a reset never moves into the past.
    func notOlder(than before: AgentUsage?) -> AgentUsage {
        guard let before else { return self }
        var result = self
        result.windows = windows.map { new in
            guard let old = before.windows.first(where: { $0.minutes == new.minutes }), let was = old.resets, let will = new.resets else { return new }
            return will < was - 120 || abs(will.timeIntervalSince(was)) <= 120 && new.share < old.share ? old : new
        }
        return result
    }

    /// A limit that is known to be reached counts more than an older percentage.
    func merged(with other: AgentUsage?) -> AgentUsage {
        guard let other else { return self }
        let (old, new) = seen <= other.seen ? (self, other) : (other, self)
        var result = new
        for window in old.windows where !new.windows.contains(where: { $0.minutes == window.minutes }) { result.windows.append(window) }
        result.windows.sort { $0.minutes < $1.minutes }
        result.money = new.money ?? old.money
        return result
    }
}

/// The widget stores preferences only. Limits are read from the same
/// immutable snapshot as the top panel. Never synthesize an empty plan.
struct QuotaChoice {
    enum Order:String,CaseIterable { case remaining,duration,reset }
    let agent:Agent
    let windows:[AgentUsage.Window]
    let balance:AgentUsage.Money?

    init(options:[String:String],usage:[Agent:AgentUsage],now:Date,hidden:Set<String> = [],
         multi:Bool,claudeFirst:Bool = false) {
        let preset = options["agent"].flatMap(Agent.init(rawValue:))
        let key = options["quota"]?.lowercased() ?? ""
        let selected = !multi ? Int(key):nil
        let order = options["order"].flatMap(Order.init(rawValue:)) ?? .remaining
        func accepts(_ period:Int) -> Bool {
            guard let selected else { return true }
            return (selected == 43_200 && period == 44_640) || period == selected
        }
        func windowsFor(_ target:Agent) -> [AgentUsage.Window] {
            guard !hidden.contains(target.rawValue) else { return [] }
            var unique = Set<Int>()
            return (usage[target]?.windows ?? []).filter {
                $0.share.isFinite && $0.minutes > 0 && accepts($0.minutes) && unique.insert($0.minutes).inserted
            }.sorted { a,b in
                switch order {
                case .remaining: return (a.remaining(at:now),a.minutes) < (b.remaining(at:now),b.minutes)
                case .duration: return a.minutes < b.minutes
                case .reset: return (a.resets ?? .distantFuture,a.minutes) < (b.resets ?? .distantFuture,b.minutes)
                }
            }
        }
        let ranking:[Agent] = (claudeFirst ? [.claude,.codex]:[.codex,.claude]) + Agent.allCases.filter(\.needsKey)
        let best = ranking.filter { !windowsFor($0).isEmpty }.min { a,b in
            let first = AgentUsage.limiting(windowsFor(a),at:now)
            let second = AgentUsage.limiting(windowsFor(b),at:now)
            return (first?.remaining(at:now) ?? 1) < (second?.remaining(at:now) ?? 1)
        }
        let provider = preset ?? best ?? ranking[0]
        agent = provider
        let candidates = windowsFor(provider)
        windows = multi ? Array(candidates.prefix(3)):[AgentUsage.limiting(candidates,at:now)].compactMap { $0 }
        if preset != nil,!hidden.contains(provider.rawValue),selected == nil,
           let value = usage[provider]?.money,value.left.isFinite { balance = value }
        else { balance = nil }
    }
}

// MARK: - What the agents write and answer

extension AgentUsage {
    private static func object(_ data: Data) -> [String: Any]? { try? JSONSerialization.jsonObject(with: data) as? [String: Any] }
    private static func number(_ value: Any?) -> Double? {
        let number = (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap { Double($0.trimmingCharacters(in: CharacterSet(charactersIn: "% "))) }
        return number.flatMap { $0.isFinite ? $0 : nil }
    }
    private static func share(_ percent: Double) -> Double { min(1, max(0, percent / 100)) }
    private static func date(_ value: Any?, unit: Double = 1) -> Date? {
        number(value).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0 / unit) : nil }
    }
    private static func moment(_ value: Any?) -> Date? {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let text = value as? String else { return nil }
        if let date = format.date(from: text) { return date }
        format.formatOptions = [.withInternetDateTime]
        return format.date(from: text)
    }

    /// One line of a Codex session. Most of its lines are the conversation and have no limits.
    static func codex(line: Data) -> AgentUsage? {
        guard let line = object(line), let seen = moment(line["timestamp"]),
              let limits = (line["payload"] as? [String: Any])?["rate_limits"] as? [String: Any],
              (limits["limit_id"] as? String ?? "codex") == "codex" else { return nil }
        let windows = ["primary", "secondary"].compactMap { key -> Window? in
            guard let window = limits[key] as? [String: Any], let percent = number(window["used_percent"]),
                  let minutes = number(window["window_minutes"]), minutes > 0 else { return nil }
            return Window(minutes: Int(minutes), share: share(percent), resets: date(window["resets_at"]))
        }
        guard let first = windows.first else { return nil }
        // Two limits of the same length would be one and the same to everything else here.
        return AgentUsage(windows: [first] + windows.dropFirst().filter { $0.minutes != first.minutes }, seen: seen)
    }

    /// The limits that Notchly's plugin in Claude writes down. They have the form of Claude Code's status line.
    static func claude(status: Data, seen: Date) -> AgentUsage? {
        guard let limits = object(status) else { return nil }
        let windows = [("five_hour", fiveHours), ("seven_day", week)].compactMap { key, minutes -> Window? in
            guard let window = limits[key] as? [String: Any], let percent = number(window["used_percentage"]) else { return nil }
            return Window(minutes: minutes, share: share(percent), resets: date(window["resets_at"]))
        }
        return windows.isEmpty ? nil : AgentUsage(windows: windows, seen: seen)
    }

    /// The note that Claude Code leaves in a session, also in the Claude app, when a limit is reached.
    static func claudeStop(line: Data) -> AgentUsage? {
        guard let line = object(line), let seen = moment(line["timestamp"]), let limit = line["quotaLimits"] as? [String: Any],
              limit["status"] as? String == "rejected", let resets = date(limit["resetsAt"]) else { return nil }
        let minutes: Int
        switch limit["rateLimitType"] as? String {
        case "five_hour": minutes = fiveHours
        case "seven_day": minutes = week
        // Limits of single models don't stop the others.
        default: return nil
        }
        return AgentUsage(windows: [Window(minutes: minutes, share: 1, resets: resets)], seen: seen)
    }

    static func deepseek(_ data: Data, now: Date) -> AgentUsage? {
        let sums = (object(data)?["balance_infos"] as? [[String: Any]] ?? []).compactMap { sum -> Money? in
            guard let left = number(sum["total_balance"]), let currency = sum["currency"] as? String else { return nil }
            return Money(left: left, currency: currency)
        }
        // An account can have two currencies. The one with money matters.
        return sums.max { $0.left < $1.left }.map { AgentUsage(money: $0, seen: now) }
    }

    /// The same service has two separate platforms: one counts in dollars, the Chinese one in yuan.
    static func kimi(_ data: Data, currency: String, now: Date) -> AgentUsage? {
        guard let left = number((object(data)?["data"] as? [String: Any])?["available_balance"]) else { return nil }
        return AgentUsage(money: Money(left: left, currency: currency), seen: now)
    }

    static func minimax(_ data: Data, now: Date) -> AgentUsage? {
        guard let plans = object(data)?["model_remains"] as? [[String: Any]],
              let plan = plans.first(where: { $0["model_name"] as? String == "general" }) ?? plans.first else { return nil }
        // Status 3 means that there is no such limit.
        let windows = [("current_interval", "end_time", fiveHours), ("current_weekly", "weekly_end_time", week)].compactMap { key, end, minutes -> Window? in
            guard number(plan[key + "_status"]) != 3, let percent = number(plan[key + "_used_percent"]) else { return nil }
            return Window(minutes: minutes, share: share(percent), resets: date(plan[end], unit: 1000))
        }
        return windows.isEmpty ? nil : AgentUsage(windows: windows, seen: now)
    }

    /// A key can have a limit of its own. Without one the credits of the account count.
    static func openrouter(key: Data, credits: Data?, now: Date) -> AgentUsage? {
        guard let key = object(key)?["data"] as? [String: Any] else { return nil }
        if let left = number(key["limit_remaining"]) { return AgentUsage(money: Money(left: left, currency: "USD"), seen: now) }
        guard let account = credits.flatMap(object)?["data"] as? [String: Any],
              let total = number(account["total_credits"]), let used = number(account["total_usage"]) else { return nil }
        return AgentUsage(money: Money(left: total - used, currency: "USD"), seen: now)
    }
}

/// Looks for the last line with something in it, from the end of a log that can be very long.
enum LogTail {
    static func last<T>(of url: URL, with marker: String, reach: Int = 4 << 20, piece: Int = 1 << 18, read: (Data) -> T?) -> T? {
        guard reach > 0,piece > 0,!marker.isEmpty,let file = try? FileHandle(forReadingFrom:url) else { return nil }
        defer { try? file.close() }
        guard var end = try? file.seekToEnd() else { return nil }
        let lowest = end > UInt64(reach) ? end - UInt64(reach) : 0
        let marker = Data(marker.utf8)
        // A long row may span hundreds of reads. Keep its parts in reverse
        // order and join them only once, after its beginning is known.
        var tail:[Data] = []
        var held = 0
        func parse(_ head:Data) -> T? {
            guard head.count + held >= marker.count else {
                tail.removeAll(keepingCapacity:true)
                held = 0
                return nil
            }
            var line = head
            if held > 0 {
                line.reserveCapacity(head.count+held)
                for part in tail.reversed() { line.append(part) }
                tail.removeAll(keepingCapacity:true)
                held = 0
            }
            guard line.range(of:marker) != nil else { return nil }
            return read(Data(line))
        }
        while end > lowest {
            let start = max(lowest, end > UInt64(piece) ? end - UInt64(piece) : 0)
            let bytes = Int(end-start)
            guard (try? file.seek(toOffset:start)) != nil,let part = try? file.read(upToCount:bytes),
                  part.count == bytes else { return nil }
            end = start
            // Do not split or walk the whole block when the newest line
            // already contains a complete state transition.
            var boundary = part.endIndex
            let answer:T? = part.withUnsafeBytes { (buffer:UnsafeRawBufferPointer) in
                var i = buffer.count
                while i > 0 {
                    i -= 1
                    guard buffer[i] == 10 else { continue }
                    let index = part.startIndex+i
                    if let result = parse(part[(index+1)..<boundary]) { return result }
                    boundary = index
                }
                return nil
            }
            if let answer { return answer }
            let prefix = part[..<boundary]
            if start == 0 { return parse(prefix) }
            if !prefix.isEmpty { tail.append(prefix);held += prefix.count }
        }
        return nil
    }
}

/// Says once that a limit is almost used up, once that it is gone and once that it is back.
struct AgentReminder {
    enum Kind: Equatable { case low, out, back }
    struct News: Equatable {
        let agent: Agent, window: AgentUsage.Window, kind: Kind
    }
    private struct Memory { var level: Int, window: AgentUsage.Window }
    private var known: [Agent: [Int: Memory]] = [:]

    static func level(_ used: Double) -> Int { used >= 0.995 ? 2 : used >= 0.9 ? 1 : 0 }

    /// The first look at an agent stays silent: whoever starts Notchly knows about it already.
    mutating func news(_ agent: Agent, _ windows: [AgentUsage.Window], at now: Date) -> News? {
        guard var memory = known[agent] else {
            known[agent] = Dictionary(uniqueKeysWithValues: windows.map { ($0.minutes, Memory(level: Self.level($0.used(at: now)), window: $0)) })
            return nil
        }
        var news: [News] = []
        for window in windows {
            let used = window.used(at: now), level = Self.level(used), old = memory[window.minutes]?.level ?? 0
            memory[window.minutes] = Memory(level: max(level, old), window: window)
            if level > old { news.append(News(agent: agent, window: window, kind: level == 2 ? .out : .low)) }
            // A share can go down a little by itself. Only a real reset is news.
            else if old > 0, used < 0.5 {
                memory[window.minutes]?.level = 0
                news.append(News(agent: agent, window: window, kind: .back))
            }
        }
        // Claude says when a limit starts again, but nothing more when that moment has come.
        for (minutes, old) in memory where old.level > 0 && !windows.contains(where: { $0.minutes == minutes }) && old.window.used(at: now) == 0 {
            memory[minutes] = nil
            news.append(News(agent: agent, window: old.window, kind: .back))
        }
        known[agent] = memory
        return news.first { $0.kind == .out } ?? news.first { $0.kind == .back } ?? news.first
    }
}
