import Foundation
import Security

/// Reads the limits that Codex and Claude Code leave on this Mac.
/// Their sessions are looked through only for lines with limits. Nothing is copied or sent.
final class AgentFiles {
    private struct Look { let size: Int, usage: AgentUsage? }
    private let codexFolder, claudeFolder: URL
    private let link: ClaudeLink
    private var looks: [URL: Look] = [:]
    /// What the plugin in Claude said last.
    private var heard: AgentUsage?

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser, link: ClaudeLink = ClaudeLink()) {
        codexFolder = home.appendingPathComponent(".codex/sessions")
        claudeFolder = home.appendingPathComponent(".claude/projects")
        self.link = link
    }

    var found: [Agent] {
        [(Agent.claude, claudeFolder), (.codex, codexFolder)].filter { FileManager.default.fileExists(atPath: $0.1.path) }.map(\.0)
    }

    func usage(of agent: Agent, at now: Date = Date()) -> AgentUsage? {
        switch agent {
        case .codex:
            return sessions(in: codexFolder, since: now - 31 * 86_400).prefix(8)
                .compactMap { look(at: $0, for: "\"rate_limits\"", read: AgentUsage.codex) }.max { $0.seen < $1.seen }
        case .claude:
            // A note about a reached limit is of use only until the reset. What happens after it, the note can't know.
            let stops = sessions(in: claudeFolder, since: now - 7 * 86_400).compactMap { look(at: $0, for: "\"quotaLimits\"", reach: 1 << 20, read: AgentUsage.claudeStop) }
                .filter { $0.windows.allSatisfy { ($0.resets ?? now) > now } }
            let stop = stops.reduce(nil as AgentUsage?) { $1.merged(with: $0) }
            guard let status = link.usage?.notOlder(than: heard) else { return stop }
            heard = status
            return status.merged(with: stop)
        default: return nil
        }
    }

    /// Session files that have changed lately, the newest first.
    private func sessions(in folder: URL, since: Date) -> [(url: URL, size: Int)] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else { return [] }
        var list: [(url: URL, size: Int, changed: Date)] = []
        for case let url as URL in files where url.pathExtension == "jsonl" {
            guard let values = try? url.resourceValues(forKeys: keys), let changed = values.contentModificationDate, changed > since else { continue }
            list.append((url, values.fileSize ?? 0, changed))
        }
        return list.sorted { $0.changed > $1.changed }.map { ($0.url, $0.size) }
    }

    /// Unchanged files are not read again. What was found stays when a session grows far beyond it.
    private func look(at file: (url: URL, size: Int), for marker: String, reach: Int = 4 << 20, read: (Data) -> AgentUsage?) -> AgentUsage? {
        let old = looks[file.url]
        if let old, old.size == file.size { return old.usage }
        let usage = LogTail.last(of: file.url, with: marker, reach: reach, read: read) ?? (old.map { $0.size < file.size } == true ? old?.usage : nil)
        looks[file.url] = Look(size: file.size, usage: usage)
        return usage
    }
}

/// Lets Claude pass its limits on. A small plugin of Notchly runs inside of Claude Code, in the Claude app and in the terminal,
/// hears about the limits from Claude itself and writes them into a file. It needs no access to the account.
struct ClaudeLink {
    enum Failure: Error { case settings, plugin }
    var settings = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
    var folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Notchly", isDirectory: true)
    /// The plugin as it comes with the app.
    var original = Bundle.main.resourceURL?.appendingPathComponent("claude-plugin", isDirectory: true)

    private static let market = "notchly", plugin = "notchly-limits@notchly"
    static let parts = [".claude-plugin/plugin.json", ".claude-plugin/marketplace.json", "hooks/hooks.json", "hooks/register.ts"]
    private var limits: URL { folder.appendingPathComponent("claude-limits.json") }
    /// Claude reads the plugin from here. Inside of the app its place could change.
    private var copy: URL { folder.appendingPathComponent("claude-plugin", isDirectory: true) }

    var usage: AgentUsage? {
        guard let data = try? Data(contentsOf: limits),
              let seen = (try? FileManager.default.attributesOfItem(atPath: limits.path))?[.modificationDate] as? Date else { return nil }
        return AgentUsage.claude(status: data, seen: seen)
    }

    private func load() throws -> JSONText {
        guard FileManager.default.fileExists(atPath: settings.path) else { return JSONText("{}")! }
        guard let text = try? String(contentsOf: settings, encoding: .utf8), let json = JSONText(text) else { throw Failure.settings }
        return json
    }

    /// The plugin can also be turned off in Claude itself.
    var connected: Bool {
        guard let plugins = (try? load())?.values["enabledPlugins"] as? [String: Any], plugins[Self.plugin] as? Bool == true else { return false }
        return Self.parts.allSatisfy { FileManager.default.fileExists(atPath: copy.appendingPathComponent($0).path) }
    }

    /// Puts the plugin next to Notchly's other files. An update of Notchly can bring a newer one.
    func refresh() throws {
        guard let original else { throw Failure.plugin }
        for part in Self.parts {
            let target = copy.appendingPathComponent(part)
            guard let new = try? Data(contentsOf: original.appendingPathComponent(part)) else { throw Failure.plugin }
            guard new != (try? Data(contentsOf: target)) else { continue }
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try new.write(to: target, options: .atomic)
        }
    }

    /// Writes the same two entries that Claude's own command for installing a plugin writes.
    func connect() throws {
        var json = try load()
        try refresh()
        var markets = json.values["extraKnownMarketplaces"] as? [String: Any] ?? [:], plugins = json.values["enabledPlugins"] as? [String: Any] ?? [:]
        markets[Self.market] = ["source": ["source": "directory", "path": copy.path]]
        plugins[Self.plugin] = true
        try json.set("extraKnownMarketplaces", to: markets)
        try json.set("enabledPlugins", to: plugins)
        try save(json)
    }

    func disconnect() throws {
        var json = try load()
        for (key, name) in [("extraKnownMarketplaces", Self.market), ("enabledPlugins", Self.plugin)] {
            guard var entries = json.values[key] as? [String: Any], entries.removeValue(forKey: name) != nil else { continue }
            if entries.isEmpty { json.remove(key) } else { try json.set(key, to: entries) }
        }
        try save(json)
        for file in [copy, limits] { try? FileManager.default.removeItem(at: file) }
    }

    /// The file can be a link to somewhere else, and it keeps its access rights.
    private func save(_ json: JSONText) throws {
        let files = FileManager.default, target = settings.resolvingSymlinksInPath()
        let rights = (try? files.attributesOfItem(atPath: target.path))?[.posixPermissions]
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(json.text.utf8).write(to: target, options: .atomic)
        if let rights { try files.setAttributes([.posixPermissions: rights], ofItemAtPath: target.path) }
    }
}

/// Changes one value of a JSON file and leaves the rest of its text as the user wrote it.
struct JSONText {
    private(set) var text: String
    private(set) var values: [String: Any]

    init?(_ text: String) {
        guard let values = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return nil }
        self.text = text
        self.values = values
    }

    mutating func set(_ name: String, to value: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        let fresh = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\n", with: "\n  ")
        if let place = member(name) {
            text = String(decoding: Array(text.utf8)[..<place.value.lowerBound], as: UTF8.self) + fresh + String(decoding: Array(text.utf8)[place.value.upperBound...], as: UTF8.self)
        } else {
            let start = text.firstIndex(of: "{")!
            text.replaceSubrange(start...start, with: "{\n  \"\(name)\": \(fresh)" + (values.isEmpty ? "\n" : ","))
        }
        values[name] = value
    }

    mutating func remove(_ name: String) {
        guard let place = member(name) else { return }
        let bytes = Array(text.utf8)
        var from = place.key.lowerBound, to = place.value.upperBound
        func isSpace(_ byte: UInt8) -> Bool { [9, 10, 13, 32].contains(byte) }
        // One comma goes too: the one after the value, or the one before the key if this was the last value.
        var next = to
        while isSpace(bytes[next]) { next += 1 }
        while isSpace(bytes[from - 1]) { from -= 1 }
        if bytes[next] == UInt8(ascii: ",") { to = next + 1 } else if bytes[from - 1] == UInt8(ascii: ",") { from -= 1 }
        text = String(decoding: bytes[..<from], as: UTF8.self) + String(decoding: bytes[to...], as: UTF8.self)
        values[name] = nil
    }

    /// Where a key of the outermost object and its value stand, in bytes. The text is known to be valid JSON.
    private func member(_ name: String) -> (key: Range<Int>, value: Range<Int>)? {
        let bytes = Array(text.utf8)
        func end(ofString start: Int) -> Int {
            var i = start + 1
            while bytes[i] != UInt8(ascii: "\"") { i += bytes[i] == UInt8(ascii: "\\") ? 2 : 1 }
            return i + 1
        }
        var i = bytes.firstIndex(of: UInt8(ascii: "{"))! + 1, depth = 0
        var key: (range: Range<Int>, name: String)?, start: Int?
        while i < bytes.count {
            let byte = bytes[i]
            if byte == UInt8(ascii: "\"") {
                let stop = end(ofString: i)
                if depth == 0, key == nil {
                    let word = try? JSONSerialization.jsonObject(with: Data(bytes[i..<stop]), options: .fragmentsAllowed) as? String
                    key = (i..<stop, word ?? "")
                } else if start == nil { start = i }
                i = stop
                continue
            }
            if depth == 0, byte == UInt8(ascii: ",") || byte == UInt8(ascii: "}") {
                if let key, let start, key.name == name {
                    var stop = i
                    while [9, 10, 13, 32].contains(bytes[stop - 1]) { stop -= 1 }
                    return (key.range, start..<stop)
                }
                if byte == UInt8(ascii: "}") { return nil }
                key = nil
                start = nil
            } else if byte == UInt8(ascii: "{") || byte == UInt8(ascii: "[") {
                if start == nil { start = i }
                depth += 1
            } else if byte == UInt8(ascii: "}") || byte == UInt8(ascii: "]") {
                depth -= 1
            } else if ![9, 10, 13, 32, UInt8(ascii: ":"), UInt8(ascii: ",")].contains(byte), start == nil { start = i }
            i += 1
        }
        return nil
    }
}

/// The API keys that the user entered, in the Keychain of this Mac.
enum AgentKeys {
    static func service(preview:Bool) -> String { preview ? "ua.obriy.notch.preview2.balances":"Notchly" }
    private static func item(_ agent: Agent) -> [CFString: Any] {
        let preview = Bundle.main.object(forInfoDictionaryKey:"NotchlyPreview") as? Bool == true
        return [kSecClass:kSecClassGenericPassword,kSecAttrService:service(preview:preview),kSecAttrAccount:agent.rawValue]
    }

    /// Whether there is a key, without reading it.
    static func has(_ agent: Agent) -> Bool { SecItemCopyMatching(item(agent) as CFDictionary, nil) == errSecSuccess }

    static func read(_ agent: Agent) -> String? {
        var result: CFTypeRef?
        let query = item(agent).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult static func save(_ key: String?, for agent: Agent) -> Bool {
        guard agent.needsKey else { return false }
        let query = item(agent)
        guard let key else {
            let code = SecItemDelete(query as CFDictionary)
            return code == errSecSuccess || code == errSecItemNotFound
        }
        // An unsuccessful change must leave the previous entry intact.
        let title = Bundle.main.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String ?? "Notchly"
        let attributes:[CFString:Any] = [kSecValueData:Data(key.utf8),kSecAttrLabel:"\(title) · \(agent.name)"]
        let status = SecItemUpdate(query as CFDictionary,attributes as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        return SecItemAdd(query.merging(attributes) { _,value in value } as CFDictionary,nil) == errSecSuccess
    }

    /// Keys are pasted by hand. Anything that can't be a key must not get into a request.
    static func cleaned(_ text: String) -> String? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return (8...500).contains(key.count) && key.unicodeScalars.allSatisfy { (33...126).contains($0.value) } ? key : nil
    }
}

/// Asks a service what is left on the account of the key. Only the documented addresses of these services are used.
enum AgentService {
    enum Failure: Error, Equatable { case key, offline, answer }
    typealias Load = (URLRequest) async throws -> (Data, Int)

    static func usage(of agent: Agent, key: String, now: Date = Date(), load: Load = network) async throws -> AgentUsage {
        func ask(_ address: String) async throws -> Data {
            var request = URLRequest(url: URL(string: address)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, status): (Data, Int)
            do { (data, status) = try await load(request) } catch { throw Failure.offline }
            if status == 401 || status == 403 { throw Failure.key }
            guard status == 200 else { throw Failure.answer }
            return data
        }
        func usable(_ usage: AgentUsage?) throws -> AgentUsage {
            guard let usage else { throw Failure.answer }
            return usage
        }
        switch agent {
        case .deepseek:
            return try usable(.deepseek(try await ask("https://api.deepseek.com/user/balance"), now: now))
        case .kimi:
            do { return try usable(.kimi(try await ask("https://api.moonshot.ai/v1/users/me/balance"), currency: "USD", now: now)) }
            catch Failure.key { return try usable(.kimi(try await ask("https://api.moonshot.cn/v1/users/me/balance"), currency: "CNY", now: now)) }
        case .minimax:
            let data = try await ask("https://api.minimax.io/backend/account/token_plan/remains_percent")
            // This service answers 200 to a wrong key as well.
            let code = ((try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["base_resp"] as? [String: Any])?["status_code"] as? Int
            if code == 1016 || code == 1003 { throw Failure.key }
            return try usable(.minimax(data, now: now))
        case .openrouter:
            let key = try await ask("https://openrouter.ai/api/v1/key")
            if let usage = AgentUsage.openrouter(key: key, credits: nil, now: now) { return usage }
            return try usable(.openrouter(key: key, credits: try await ask("https://openrouter.ai/api/v1/credits"), now: now))
        case .claude, .codex: throw Failure.answer
        }
    }

    /// No cookies and no cache. A redirect is not followed, because the key belongs to the service alone.
    private static let session: URLSession = {
        let setup = URLSessionConfiguration.ephemeral
        setup.httpShouldSetCookies = false
        setup.httpCookieAcceptPolicy = .never
        return URLSession(configuration: setup, delegate: NoRedirect(), delegateQueue: nil)
    }()

    static func network(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }
}
