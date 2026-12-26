import Foundation

@main
struct AgentsTests {
    static func main() async throws {
        let now = Date(timeIntervalSince1970: 1_797_900_000), folder = FileManager.default.temporaryDirectory.appendingPathComponent("AgentsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func json(_ text: String) -> Data { Data(text.utf8) }

        // Codex
        let codex = #"{"timestamp":"2026-12-21T21:51:05.681Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":11.0,"window_minutes":300,"resets_at":1797905461},"secondary":{"used_percent":17.0,"window_minutes":10080,"resets_at":1798424175}}}}"#
        let plan = AgentUsage.codex(line: json(codex))!
        precondition(plan.windows == [.init(minutes: 300, share: 0.11, resets: Date(timeIntervalSince1970: 1_797_905_461)),
                                      .init(minutes: 10_080, share: 0.17, resets: Date(timeIntervalSince1970: 1_798_424_175))])
        precondition(abs(plan.seen.timeIntervalSince1970 - 1_797_889_865.681) < 0.01)
        precondition(plan.windows[0].used(at: now) == 0.11 && plan.windows[0].used(at: now + 6000) == 0)
        precondition(plan.windows[0].remaining(at: now) == 0.89 && plan.windows[0].remaining(at: now + 6000) == 1)
        precondition(AgentUsage.limiting(plan.windows, at: now)?.remaining(at: now) == 0.83)
        precondition(AgentUsage.limiting([], at: now) == nil)
        precondition(AgentUsage.limiting(plan.windows.reversed(), at: now + 700000)?.minutes == 300)
        let exhausted = AgentUsage.Window(minutes: 300, share: 1, resets: now + 10)
        precondition(exhausted.remaining(at: now) == 0 && exhausted.remaining(at: now + 10) == 1)
        let quiet = codex.replacingOccurrences(of: #""primary":{"used_percent":11.0,"window_minutes":300,"resets_at":1797905461},"secondary":{"used_percent":17.0,"window_minutes":10080,"resets_at":1798424175}"#, with: #""primary":null,"secondary":null"#)
        precondition(quiet != codex && AgentUsage.codex(line: json(quiet)) == nil)
        precondition(AgentUsage.codex(line: json(codex.replacingOccurrences(of: #""limit_id":"codex""#, with: #""limit_id":"another_model""#))) == nil)
        precondition(AgentUsage.codex(line: json(#"{"timestamp":"2026-12-21T21:51:05Z","payload":{"text":"rate_limits"}}"#)) == nil)
        precondition(AgentUsage.codex(line: json("not a line")) == nil)

        // Claude: the percentages of the status line and the note about a reached limit.
        let status = AgentUsage.claude(status: json(#"{"five_hour":{"used_percentage":23.5,"resets_at":1797905461},"seven_day":{"used_percentage":41.2,"resets_at":1798424175}}"#), seen: now)!
        precondition(status.windows.map { ($0.share * 1000).rounded() } == [235, 412] && status.windows.map(\.minutes) == [300, 10_080])
        precondition(AgentUsage.claude(status: json(#"{"seven_day":{"used_percentage":130}}"#), seen: now)?.windows == [.init(minutes: 10_080, share: 1, resets: nil)])
        precondition(AgentUsage.claude(status: json("{}"), seen: now) == nil)
        func stop(_ kind: String, _ status: String = "rejected") -> Data {
            json(#"{"type":"assistant","timestamp":"2026-12-22T00:41:00.000Z","quotaLimits":{"status":"\#(status)","resetsAt":1797905461,"rateLimitType":"\#(kind)"}}"#)
        }
        let stopped = AgentUsage.claudeStop(line: stop("five_hour"))!
        precondition(stopped.windows == [.init(minutes: 300, share: 1, resets: Date(timeIntervalSince1970: 1_797_905_461))])
        precondition(AgentUsage.claudeStop(line: stop("seven_day"))?.windows.first?.minutes == 10_080)
        precondition(AgentUsage.claudeStop(line: stop("seven_day_opus")) == nil && AgentUsage.claudeStop(line: stop("five_hour", "allowed")) == nil)
        // The newer report wins, and a window that it doesn't mention stays.
        let both = AgentUsage(windows: status.windows, seen: stopped.seen - 60).merged(with: stopped)
        precondition(both.windows == [stopped.windows[0], status.windows[1]] && both.seen == stopped.seen)
        precondition(stopped.merged(with: AgentUsage(windows: status.windows, seen: stopped.seen + 60)).windows == status.windows)
        precondition(stopped.merged(with: nil) == stopped)
        // An idle session of Claude Code repeats old numbers. A real reset is believed.
        func heard(_ share: Double, _ resets: Double) -> AgentUsage { AgentUsage(windows: [.init(minutes: 300, share: share, resets: now + resets)], seen: now) }
        precondition(heard(0.4, 3600).notOlder(than: heard(0.92, 3600)).windows == heard(0.92, 3600).windows)
        precondition(heard(0.95, 3600).notOlder(than: heard(0.92, 3630)).windows == heard(0.95, 3600).windows)
        precondition(heard(0.02, 21_600).notOlder(than: heard(0.92, 3600)).windows == heard(0.02, 21_600).windows)
        precondition(heard(0.5, 600).notOlder(than: heard(0.1, 18_000)).windows == heard(0.1, 18_000).windows)
        precondition(heard(0.4, 3600).notOlder(than: nil) == heard(0.4, 3600))

        // Services with an API key
        let deepseek = AgentUsage.deepseek(json(#"{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"0.00"},{"currency":"USD","total_balance":"4.20","granted_balance":"0.20","topped_up_balance":"4.00"}]}"#), now: now)
        precondition(deepseek?.money == .init(left: 4.2, currency: "USD") && deepseek?.windows.isEmpty == true)
        precondition(AgentUsage.deepseek(json(#"{"error":{"message":"no"}}"#), now: now) == nil)
        precondition(AgentUsage.kimi(json(#"{"code":0,"data":{"available_balance":49.58894,"voucher_balance":46.58893,"cash_balance":3.00001}}"#), currency: "CNY", now: now)?.money == .init(left: 49.58894, currency: "CNY"))
        precondition(AgentUsage.kimi(json(#"{"error":{"message":"no"}}"#), currency: "USD", now: now) == nil)
        let minimax = #"{"model_remains":[{"model_name":"video","current_interval_used_percent":"99%"},{"model_name":"general","current_interval_used_percent":"8%","current_interval_status":1,"end_time":1797905461000,"current_weekly_used_percent":"100%","current_weekly_status":2,"weekly_end_time":1798424175000}],"base_resp":{"status_code":0}}"#
        precondition(AgentUsage.minimax(json(minimax), now: now)?.windows == [.init(minutes: 300, share: 0.08, resets: Date(timeIntervalSince1970: 1_797_905_461)),
                                                                            .init(minutes: 10_080, share: 1, resets: Date(timeIntervalSince1970: 1_798_424_175))])
        precondition(AgentUsage.minimax(json(minimax.replacingOccurrences(of: #""current_weekly_status":2"#, with: #""current_weekly_status":3"#)), now: now)?.windows.count == 1)
        precondition(AgentUsage.minimax(json(#"{"base_resp":{"status_code":1016,"status_msg":"invalid api key"}}"#), now: now) == nil)
        let account = json(#"{"data":{"total_credits":25,"total_usage":12.5}}"#)
        precondition(AgentUsage.openrouter(key: json(#"{"data":{"label":"x","limit":10,"limit_remaining":7.5,"usage":2.5}}"#), credits: account, now: now)?.money?.left == 7.5)
        precondition(AgentUsage.openrouter(key: json(#"{"data":{"label":"x","limit":null,"limit_remaining":null,"usage":2.5}}"#), credits: account, now: now)?.money?.left == 12.5)
        precondition(AgentUsage.openrouter(key: json(#"{"data":{"limit_remaining":null}}"#), credits: nil, now: now) == nil)

        // The end of a long log, whatever the size of the pieces it is read in.
        let log = folder.appendingPathComponent("log.jsonl"), filler = String(repeating: "x", count: 900)
        let older = codex.replacingOccurrences(of: "11.0", with: "5.0")
        try json(([older, codex, quiet] + (0..<40).map { _ in #"{"text":"\#(filler)"}"# }).joined(separator: "\n") + "\n").write(to: log)
        for piece in [64, 700, 1024, 5000, 1 << 18] {
            precondition(LogTail.last(of: log, with: "\"rate_limits\"", piece: piece, read: AgentUsage.codex) == plan)
        }
        precondition(LogTail.last(of: log, with: "\"rate_limits\"", reach: 2000, piece: 300, read: AgentUsage.codex) == nil)
        precondition(LogTail.last(of: log, with: "nothing", read: { $0 }) == nil)
        precondition(LogTail.last(of: folder.appendingPathComponent("missing"), with: "x", read: { $0 }) == nil)
        try json(codex).write(to: log)
        precondition(LogTail.last(of: log, with: "\"rate_limits\"", piece: 100, read: AgentUsage.codex) == plan)

        // The newline or marker may straddle any block boundary. Stop after
        // the first accepted record, including when the file lacks a final LF.
        for ending in ["","\n","\n\n"] {
            let rows = ["·💎·","flag: старый","","×××","xxflag: 🐹","flag: skip"]
            let bytes = Data((rows.joined(separator:"\n")+ending).utf8)
            try bytes.write(to:log)
            for size in 1...bytes.count+1 {
                var seen:[String] = []
                let result:String? = LogTail.last(of:log,with:"flag:",piece:size) { line in
                    let value = String(decoding:line,as:UTF8.self)
                    seen.append(value)
                    return value.hasSuffix("skip") ? nil:value
                }
                precondition(result == rows[4] && seen == [rows[5],rows[4]])
            }
        }
        let big = "flag: " + String(repeating:"a",count:2 << 20)
        try Data((big+"\nno state here").utf8).write(to:log)
        precondition(LogTail.last(of:log,with:"flag:",piece:8192,read:{ $0.count }) == big.utf8.count)
        precondition(LogTail.last(of:log,with:"flag:",reach:4096,piece:8192,read:{ $0.count }) == nil)
        precondition(LogTail.last(of:log,with:"flag:",piece:0,read:{ $0.count }) == nil)
        precondition(LogTail.last(of:log,with:"flag:",reach:-1,read:{ $0.count }) == nil)

        // The news about a limit: silent at first, then every step once.
        var reminder = AgentReminder()
        func window(_ share: Double, _ resets: Double = 3600, _ minutes: Int = 300) -> AgentUsage.Window { .init(minutes: minutes, share: share, resets: now + resets) }
        func news(_ windows: [AgentUsage.Window], _ time: Double, _ agent: Agent = .codex) -> AgentReminder.Kind? { reminder.news(agent, windows, at: now + time)?.kind }
        precondition(news([window(0.95)], 0) == nil && news([window(1)], 10) == .out && news([window(1)], 20) == nil)
        precondition(news([window(1)], 3601) == .back && news([window(1)], 3700) == nil && news([window(0.2, 20_000)], 4000) == nil)
        precondition(news([window(0.91, 20_000)], 5000) == .low && news([window(0.93, 20_000)], 5100) == nil && news([window(0.89, 20_000)], 5200) == nil)
        precondition(news([window(0.92, 20_000)], 5300) == nil && news([window(0.02, 30_000)], 5400) == .back)
        precondition(news([window(0.92, 30_000), window(1, 90_000, 10_080)], 5500) == .out)
        // Claude in its app mentions a limit only when it is reached.
        precondition(news([], 0, .claude) == nil && news([window(1)], 60, .claude) == .out)
        precondition(news([window(1)], 120, .claude) == nil && news([], 3500, .claude) == nil && news([], 3601, .claude) == .back && news([], 3700, .claude) == nil)

        // Session files in a made-up home folder
        let home = folder.appendingPathComponent("home"), plugin = URL(fileURLWithPath: "Resources/claude-plugin")
        let link = ClaudeLink(settings: home.appendingPathComponent(".claude/settings.json"), folder: folder.appendingPathComponent("it's Notchly"), original: plugin)
        let files = AgentFiles(home: home, link: link)
        precondition(files.found.isEmpty && files.usage(of: .codex, at: now) == nil && files.usage(of: .claude, at: now) == nil)
        func write(_ text: String, _ path: String, age: TimeInterval) throws {
            let url = home.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try json(text).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: now - age], ofItemAtPath: url.path)
        }
        try write(older.replacingOccurrences(of: "21:51", with: "20:00") + "\n", ".codex/sessions/2026/12/20/rollout-a.jsonl", age: 10)
        try write(codex + "\n" + quiet + "\n", ".codex/sessions/2026/12/21/rollout-b.jsonl", age: 500)
        let watched = AgentFileIndex.physical(home.appendingPathComponent(".codex/sessions"))
        AgentFileIndex.shared.start([watched])
        precondition(files.found == [.codex] && files.usage(of: .codex, at: now) == plan)
        // A replacement can have the same byte count but different limits.
        let replaced = codex.replacingOccurrences(of: "11.0", with: "24.0")
        try write(replaced + "\n" + quiet + "\n", ".codex/sessions/2026/12/21/rollout-b.jsonl", age: 2)
        AgentFileIndex.shared.changed([watched.appendingPathComponent("2026/12/21/rollout-b.jsonl")])
        precondition(files.usage(of: .codex, at: now)?.windows.first?.share == 0.24)
        AgentFileIndex.shared.stop([watched])
        let note = String(decoding: stop("five_hour"), as: UTF8.self)
        try write(note + "\n", ".claude/projects/x/session.jsonl", age: 5)
        precondition(files.found == [.claude, .codex] && files.usage(of: .claude, at: now) == stopped)
        // The note stays known while the session grows, and is gone after the reset.
        try write(note + "\n" + String(repeating: #"{"text":"\#(filler)"}"# + "\n", count: 5000), ".claude/projects/x/session.jsonl", age: 1)
        precondition(files.usage(of: .claude, at: now) == stopped && files.usage(of: .claude, at: now + 6000) == nil)

        // The plugin in Claude: the settings keep everything else, and disconnecting leaves no trace.
        let mine = """
        {
          "theme" : "dark",
          "enabledPlugins": { "warp@claude-code-warp": true },
          "nested": { "enabledPlugins": [1, "}", { "a\\"b": null }] }
        }
        """
        func text() -> String { (try? String(contentsOf: link.settings, encoding: .utf8)) ?? "" }
        func dictionary(_ key: String) -> [String: Any] { JSONText(text())?.values[key] as? [String: Any] ?? [:] }
        let copy = link.folder.appendingPathComponent("claude-plugin"), limits = link.folder.appendingPathComponent("claude-limits.json")
        for start in [mine, #"{"extraKnownMarketplaces":{"other":{"source":{"source":"github","repo":"a/b"}}},"enabledPlugins":{}}"#, "{}", #"{"a":1}"#, "{\n  \"a\": [1, 2]\n}\n"] {
            try json(start).write(to: link.settings)
            let before = JSONText(start)!.values
            precondition(!link.connected)
            try link.connect()
            precondition(link.connected && dictionary("enabledPlugins")["notchly-limits@notchly"] as? Bool == true)
            let source = (dictionary("extraKnownMarketplaces")["notchly"] as? [String: Any])?["source"] as? [String: String]
            precondition(source == ["source": "directory", "path": copy.path])
            for part in ClaudeLink.parts { precondition(try! Data(contentsOf: copy.appendingPathComponent(part)) == Data(contentsOf: plugin.appendingPathComponent(part))) }
            let after = JSONText(text())!.values
            for (key, value) in before {
                guard let old = value as? [String: Any] else { precondition((after[key] as AnyObject).isEqual(value)); continue }
                for (name, inner) in old { precondition(((after[key] as! [String: Any])[name] as AnyObject).isEqual(inner)) }
            }
            try link.connect()
            precondition(JSONText(text())!.values as NSDictionary == after as NSDictionary)
            try link.disconnect()
            let empty = before.filter { ($0.value as? [String: Any])?.isEmpty != true } as NSDictionary
            precondition(!link.connected && JSONText(text())!.values.filter { ($0.value as? [String: Any])?.isEmpty != true } as NSDictionary == empty)
            precondition(!FileManager.default.fileExists(atPath: copy.path))
        }
        try json(mine).write(to: link.settings)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: link.settings.path)
        try link.connect()
        precondition(text().contains("\"theme\" : \"dark\"") && text().hasSuffix("{ \"a\\\"b\": null }] }\n}"))
        precondition((try! FileManager.default.attributesOfItem(atPath: link.settings.path)[.posixPermissions] as? Int) == 0o600)
        // What the plugin writes, and an update of the plugin with the app.
        try json(#"{"five_hour":{"used_percentage":23.5,"resets_at":1797905461},"seven_day":{"used_percentage":41.2,"resets_at":1798424175}}"#).write(to: limits)
        precondition(link.usage?.windows == status.windows && files.usage(of: .claude, at: now + 6000)?.windows == status.windows)
        try json("old").write(to: copy.appendingPathComponent("hooks/register.ts"))
        try link.refresh()
        precondition(try! Data(contentsOf: copy.appendingPathComponent("hooks/register.ts")) == Data(contentsOf: plugin.appendingPathComponent("hooks/register.ts")))
        // Turned off in Claude itself.
        try json(text().replacingOccurrences(of: "\"notchly-limits@notchly\" : true", with: "\"notchly-limits@notchly\" : false")).write(to: link.settings)
        precondition(!link.connected)
        // Nothing changes when something is wrong.
        try json("not json").write(to: link.settings)
        do { try link.connect(); preconditionFailure() } catch ClaudeLink.Failure.settings {}
        precondition(text() == "not json")
        try json("{}").write(to: link.settings)
        do { try ClaudeLink(settings: link.settings, folder: link.folder, original: folder.appendingPathComponent("nowhere")).connect(); preconditionFailure() } catch ClaudeLink.Failure.plugin {}
        precondition(text() == "{}")

        // Requests: the right address, the key only in the header, and clear reasons for a failure.
        precondition(AgentKeys.cleaned("  sk-0123456789\n") == "sk-0123456789" && AgentKeys.cleaned("sk 0123456789") == nil && AgentKeys.cleaned("ключ-0123456") == nil && AgentKeys.cleaned("x") == nil)
        var asked: [String] = []
        func ask(_ agent: Agent, _ answers: [String: (String, Int)]) async throws -> Result<AgentUsage, AgentService.Failure> {
            asked = []
            do {
                return .success(try await AgentService.usage(of: agent, key: "sk-made-up", now: now) { request in
                    let url = request.url!
                    precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-made-up" && !url.absoluteString.contains("made-up"))
                    asked.append(url.host!)
                    guard let found = answers[url.host! + url.path] else { throw URLError(.notConnectedToInternet) }
                    return (json(found.0), found.1)
                })
            } catch let failure as AgentService.Failure { return .failure(failure) }
        }
        let deep = "api.deepseek.com/user/balance", money = #"{"balance_infos":[{"currency":"USD","total_balance":"4.20"}]}"#
        for (body, code, wanted) in [("{}", 401, AgentService.Failure.key), ("{}", 403, .key), ("{}", 200, .answer), ("", 500, .answer)] {
            let result = try await ask(.deepseek, [deep: (body, code)])
            precondition(result == .failure(wanted))
        }
        var result = try await ask(.deepseek, [deep: (money, 200)])
        precondition(result == .success(AgentUsage(money: .init(left: 4.2, currency: "USD"), seen: now)))
        result = try await ask(.deepseek, [:])
        precondition(result == .failure(.offline))
        let world = "api.moonshot.ai/v1/users/me/balance", china = "api.moonshot.cn/v1/users/me/balance", sum = #"{"code":0,"data":{"available_balance":12}}"#
        result = try await ask(.kimi, [world: ("{}", 401), china: (sum, 200)])
        precondition(result == .success(AgentUsage(money: .init(left: 12, currency: "CNY"), seen: now)) && asked == ["api.moonshot.ai", "api.moonshot.cn"])
        result = try await ask(.kimi, [world: (sum, 200)])
        precondition(result == .success(AgentUsage(money: .init(left: 12, currency: "USD"), seen: now)) && asked == ["api.moonshot.ai"])
        let plans = "api.minimax.io/backend/account/token_plan/remains_percent"
        result = try await ask(.minimax, [plans: (minimax, 200)])
        precondition(result == .success(AgentUsage.minimax(json(minimax), now: now)!))
        result = try await ask(.minimax, [plans: (#"{"base_resp":{"status_code":1016}}"#, 200)])
        precondition(result == .failure(.key))
        let router = "openrouter.ai/api/v1/key", credits = "openrouter.ai/api/v1/credits", free = #"{"data":{"limit_remaining":null}}"#
        result = try await ask(.openrouter, [router: (free, 200), credits: (#"{"data":{"total_credits":25,"total_usage":12.5}}"#, 200)])
        precondition(result == .success(AgentUsage(money: .init(left: 12.5, currency: "USD"), seen: now)))
        result = try await ask(.openrouter, [router: (free, 200), credits: ("{}", 403)])
        precondition(result == .failure(.key))
        print("PASS — Codex and Claude limits, session files, the plugin in Claude, requests and balances of four services, reminders")
    }
}
