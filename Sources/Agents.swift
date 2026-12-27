import AppKit
import Combine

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
    @Published private(set) var storageFailures = Set<Agent>()
    private var requests:[Agent:(id:UUID,task:Task<Void,Never>)] = [:]
    private func forget(_ agent:Agent) {
        requests.removeValue(forKey:agent)?.task.cancel()
        if asking.contains(agent) { asking.remove(agent) }
        if usage[agent] != nil { usage[agent] = nil }
        if failures[agent] != nil { failures[agent] = nil }
        asked[agent] = nil
    }
    deinit {
        loop?.cancel()
        checkingKeys?.cancel()
        for request in requests.values { request.task.cancel() }
    }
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

    // Cache presence only. A panel restart can share a pending lookup, and
    // a successful edit cancels its result before it can replace the new state.
    private var checkingKeys: Task<Set<Agent>,Never>?
    private var keyPresence = Set<Agent>()
    private var checkAfter: ContinuousClock.Instant?

    private func refreshKeys() async -> Set<Agent>? {
        if let checkAfter, .now < checkAfter { return keyPresence }
        let task: Task<Set<Agent>,Never>
        if let checkingKeys { task = checkingKeys }
        else {
            task = Task.detached(priority:.utility) { [has = sources.has] in
                Set(Agent.allCases.filter { $0.needsKey && !Task.isCancelled && has($0) })
            }
            checkingKeys = task
        }
        let present = await task.value
        guard !Task.isCancelled, !task.isCancelled else { return nil }
        checkingKeys = nil
        keyPresence = present
        checkAfter = .now + .seconds(120)
        return present
    }

    private func refresh() async {
        let local = await sources.local()
        guard !Task.isCancelled, let keys = await refreshKeys(), !Task.isCancelled else { return }
        let now = Date(), list = Agent.allCases.filter { $0.needsKey ? keys.contains($0) : local.found.contains($0) }
        if list != found {
            for agent in found where agent.needsKey && !list.contains(agent) { forget(agent) }
            found = list
        }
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
        let id = UUID()
        let task = Task { [weak self, sources] in
            let answer: Result<AgentUsage, AgentService.Failure>
            do {
                // macOS can ask the user about the Keychain first. The panel must not wait for that.
                guard !Task.isCancelled else { return }
                let saved = key == nil ? await Task.detached { sources.key(agent) }.value : key
                guard !Task.isCancelled else { return }
                guard let saved else { throw AgentService.Failure.key }
                answer = .success(try await sources.ask(agent, saved))
            } catch { answer = .failure(error as? AgentService.Failure ?? .offline) }
            guard let self,!Task.isCancelled,requests[agent]?.id == id else { return }
            requests[agent] = nil
            asking.remove(agent)
            guard found.contains(agent) else { return }
            switch answer {
            case .success(let new):
                guard new.seen >= (usage[agent]?.seen ?? .distantPast) else { return }
                usage[agent] = new
                failures[agent] = nil
            case .failure(let failure):
                failures[agent] = failure
                // Without a connection the last known balance is better than nothing.
                if failure == .key { usage[agent] = nil }
            }
        }
        requests[agent] = (id,task)
    }

    /// Saves a pasted key and tries it at once. Without a key the service is forgotten.
    @discardableResult func setKey(_ text: String?, for agent: Agent) -> Bool {
        guard agent.needsKey else { return false }
        let next = text.flatMap(AgentKeys.cleaned)
        guard text == nil || next != nil else { return false }
        guard sources.save(next,agent) else { storageFailures.insert(agent);return false }
        storageFailures.remove(agent)
        checkingKeys?.cancel()
        checkingKeys = nil
        checkAfter = nil
        keyPresence.removeAll()
        forget(agent)
        guard let next else {
            found.removeAll { $0 == agent }
            return true
        }
        if !found.contains(agent) { found = Agent.allCases.filter { found.contains($0) || $0 == agent } }
        ask(agent,next)
        return true
    }

    func balanceWarning(_ agent:Agent) -> String? {
        if storageFailures.contains(agent) {
            return tr("Не вдалося змінити запис у В’язці ключів.","Unable to change the Keychain entry.","Не удалось изменить запись в Связке ключей.")
        }
        switch failures[agent] {
        case .offline:return tr("Немає з’єднання","Offline","Нет соединения")
        case .answer:return tr("Немає свіжих даних","No recent data","Нет свежих данных")
        case .key:return tr("Перевір ключ","Check key","Проверьте ключ")
        case nil:return nil
        }
    }

    /// Adds Notchly's plugin to Claude, or takes it out again.
    func linkClaude(_ on: Bool) -> Bool {
        do { try sources.link(on) } catch { return false }
        claudeLinked = on
        restart()
        return true
    }
}
