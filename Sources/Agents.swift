import AppKit
import SwiftUI

/// The limits of AI agents for the page, and the news about them for the cards.
@MainActor
final class Agents: ObservableObject {
    /// What each agent said last.
    @Published private(set) var usage: [Agent: AgentUsage] = [:]
    /// Why a service with a key said nothing.
    @Published private(set) var failures: [Agent: AgentService.Failure] = [:]
    /// Agents that work on this Mac, and services that have a key.
    @Published private(set) var found: [Agent] = []
    /// Whether Claude Code passes its percentages on.
    @Published private(set) var claudeLinked = false
    @Published private(set) var asking = Set<Agent>()
    var announce: (AgentReminder.News) -> Void = { _ in }
    var options = PanelOptions.Agents() {
        didSet {
            if options.cards != oldValue.cards || options.hidden != oldValue.hidden || loop == nil { restart() }
        }
    }
    var onPage = false { didSet { if onPage != oldValue { restart() } } }
    var inSettings = false { didSet { if inSettings != oldValue { restart() } } }
    /// A live badge only needs local limits. Never ask keyed services for a badge.
    var hasLiveBadge = false { didSet { if hasLiveBadge != oldValue && !watched { restart() } } }
    var inDock = false { didSet { if inDock != oldValue { restart() } } }
    private var watched: Bool { onPage || inSettings }

    var shown: [Agent] { found.filter { !options.hidden.contains($0.rawValue) } }

    /// Everything outside of this class. The checks replace it with made-up data.
    struct Sources {
        var local: () async -> (found: [Agent], usage: [Agent: AgentUsage], linked: Bool)
        var has: (Agent) -> Bool = AgentKeys.has
        var key: (Agent) -> String? = AgentKeys.read
        var save: (String?, Agent) -> Bool = { AgentKeys.save($0, for: $1) }
        var ask: (Agent, String) async throws -> AgentUsage = { try await AgentService.usage(of: $0, key: $1) }
        var link: (Bool) throws -> Void = { try $0 ? ClaudeLink().connect() : ClaudeLink().disconnect() }

        static var real: Sources {
            let reader = Reader()
            return Sources(local: { await reader.read() })
        }
        private actor Reader {
            private let files = AgentFiles()
            private var fresh = false
            func read() -> (found: [Agent], usage: [Agent: AgentUsage], linked: Bool) {
                if !fresh, ClaudeLink().connected { try? ClaudeLink().refresh() }
                fresh = true
                let found = files.found
                return (found, Dictionary(uniqueKeysWithValues: found.compactMap { agent in files.usage(of: agent).map { (agent, $0) } }), ClaudeLink().connected)
            }
        }
    }
    private let sources: Sources
    private var loop: Task<Void, Never>?
    private var reminder = AgentReminder()
    private var asked: [Agent: Date] = [:]

    init(sources: Sources? = nil) { self.sources = sources ?? .real }

    /// A closed panel only refreshes its local limits for cards or a visible badge.
    func restart() {
        loop?.cancel()
        loop = nil
        guard watched || options.cards || hasLiveBadge || inDock else { return }
        loop = Task(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                let delay = self?.watched == true ? 8 : self?.hasLiveBadge == true || self?.inDock == true ? 30 : 60
                try? await Task.sleep(for: .seconds(delay), tolerance: .seconds(3))
            }
        }
    }

    private func refresh() async {
        let local = await sources.local()
        guard !Task.isCancelled else { return }
        let now = Date(), list = Agent.allCases.filter { $0.needsKey ? sources.has($0) : local.found.contains($0) }
        if list != found { found = list }
        if local.linked != claudeLinked { claudeLinked = local.linked }
        for agent in Agent.allCases where !agent.needsKey && usage[agent] != local.usage[agent] { usage[agent] = local.usage[agent] }
        let news = local.found.compactMap { reminder.news($0, local.usage[$0]?.windows ?? [], at: now) }
        // Two agents can have news at the same time. The cards come one after another.
        for (place, item) in news.filter({ options.cards && shown.contains($0.agent) }).enumerated() {
            if place == 0 { announce(item); continue }
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(place) * 7) { [weak self] in self?.announce(item) }
        }
        // Services are asked only while somebody looks at the page.
        if watched { for agent in shown where agent.needsKey && -(asked[agent]?.timeIntervalSinceNow ?? -.infinity) > 120 { ask(agent) } }
    }

    func requestBalance(_ agent:Agent) {
        guard agent.needsKey,shown.contains(agent) else { return }
        ask(agent)
    }

    private func ask(_ agent: Agent, _ key: String? = nil) {
        guard !asking.contains(agent) else { return }
        asking.insert(agent)
        asked[agent] = Date()
        Task { [weak self, sources] in
            let answer: Result<AgentUsage, AgentService.Failure>
            do {
                // macOS can ask the user about the Keychain first. The panel must not wait for that.
                let saved = key == nil ? await Task.detached { sources.key(agent) }.value : key
                guard let saved else { throw AgentService.Failure.key }
                answer = .success(try await sources.ask(agent, saved))
            } catch { answer = .failure(error as? AgentService.Failure ?? .offline) }
            guard let self else { return }
            asking.remove(agent)
            guard found.contains(agent) else { return }
            switch answer {
            case .success(let new): usage[agent] = new; failures[agent] = nil
            case .failure(let failure):
                failures[agent] = failure
                // Without a connection the last known balance is better than nothing.
                if failure == .key { usage[agent] = nil }
            }
        }
    }

    /// Saves a pasted key and tries it at once. Without a key the service is forgotten.
    @discardableResult func setKey(_ text: String?, for agent: Agent) -> Bool {
        guard let text else {
            _ = sources.save(nil, agent)
            found.removeAll { $0 == agent }
            usage[agent] = nil
            failures[agent] = nil
            asked[agent] = nil
            return true
        }
        guard let key = AgentKeys.cleaned(text), sources.save(key, agent) else { return false }
        if !found.contains(agent) { found = Agent.allCases.filter { found.contains($0) || $0 == agent } }
        failures[agent] = nil
        ask(agent, key)
        return true
    }

    /// Adds Notchly's plugin to Claude, or takes it out again.
    func linkClaude(_ on: Bool) -> Bool {
        do { try sources.link(on) } catch { return false }
        claudeLinked = on
        restart()
        return true
    }
}

// MARK: - Words

extension AgentUsage.Window {
    func left(at now: Date) -> String {
        let text = SystemLoad.percent(remaining(at: now))
        return tr("Лишилося \(text)","\(text) left","осталось \(text)")
    }

    /// The length of the limit: "5 годин", "тиждень".
    var title: String {
        switch minutes {
        case AgentUsage.week: return tr("Тиждень", "Week")
        case 43_200, 44_640: return tr("Місяць", "Month")
        case 1440: return tr("Доба", "Day")
        default: break
        }
        let hours = minutes / 60
        guard minutes % 60 == 0 else { return tr("\(minutes) хв","\(minutes) min","\(minutes) мин") }
        // Ukrainian counts 1 година, 2–4 години, 5 годин.
        let word = (11...14).contains(hours % 100) ? "годин" : [1: "година", 2: "години", 3: "години", 4: "години"][hours % 10] ?? "годин"
        return tr("\(hours) \(word)", hours == 1 ? "1 hour" : "\(hours) hours")
    }

    /// When the limit starts again, in as few words as possible.
    func reset(from now: Date) -> String? {
        guard let resets, resets > now else { return nil }
        let locale = AppLanguage.current.locale
        if resets.timeIntervalSince(now) < 20 * 3600 { return resets.formatted(.dateTime.hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits).locale(locale)) }
        if resets.timeIntervalSince(now) < 6 * 86_400 {
            return resets.formatted(.dateTime.weekday(.abbreviated).locale(locale)) + " " + resets.formatted(.dateTime.hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits).locale(locale))
        }
        return resets.formatted(.dateTime.day().month(.abbreviated).locale(locale))
    }
}

extension AgentUsage.Money {
    var text: String { left.formatted(.currency(code: currency).presentation(.narrow).locale(AppLanguage.current.locale)) }
}

extension AgentUsage {
    static func color(_ used: Double) -> Color { used >= 0.9 ? obCoral : used >= 0.7 ? obAmber : obLilac }

    /// How long ago the agent said this. Fresh numbers need no remark.
    func age(at now: Date) -> String? {
        let minutes = Int(now.timeIntervalSince(seen) / 60)
        if minutes < 10 { return nil }
        if minutes < 60 { return tr("\(minutes) хв тому","\(minutes) min ago","\(minutes) мин назад") }
        if minutes < 24 * 60 { return tr("\(minutes / 60) год тому","\(minutes / 60) h ago","\(minutes / 60) ч назад") }
        return seen.formatted(.dateTime.day().month(.abbreviated).locale(AppLanguage.current.locale))
    }
}
