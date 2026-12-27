import AppKit

extension AgentActivity {
    func provider(left: Bool) -> Agent? {
        if both { return left ? .codex : .claude }
        if codex.visible { return .codex }
        if claude.visible { return .claude }
        return nil
    }
}

extension AgentLiveSession {
    func isProject(for provider: Agent) -> Bool {
        agent == provider && parent == nil && origin != nil
    }
    var canNavigate: Bool {
        guard let origin, origin.host == nil else { return true }
        return origin.client != .terminal && origin.client != .editor
    }
    var projectLabel: String {
        origin?.project ?? tr("Проєкт невідомий", "Unknown project", "Проект неизвестен")
    }
    var provider: String { agent == .claude ? "Claude Code" : "Codex" }
    var launchName: String {
        if let host = origin?.host {
            return host.name + (host.viaClaude ? " → Claude Code" : "")
        }
        switch origin?.client {
        case .terminal: return tr("Термінал", "Terminal", "Терминал")
        case .editor: return tr("Редактор", "Editor", "Редактор")
        case .desktop: return "Codex Desktop"
        default: return tr("Джерело невідоме", "Unknown source", "Источник неизвестен")
        }
    }
}

@MainActor
enum AgentNavigator {
    enum Action: Equatable {
        case open(AgentLiveSession), preview(NotchCard), page
    }

    static func action(_ activity: AgentActivity, left: Bool, hover: Bool,
                       options: PanelOptions.Agents, sessions: [AgentLiveSession]) -> Action {
        guard let agent = activity.provider(left: left) else { return .page }
        let choices = options.showsOrigins ? sessions.filter { $0.isProject(for: agent) } : []
        let pending = agent == .codex ? activity.codex.questions : activity.claude.questions
        if options.questions == .preview, !pending.isEmpty,
           hover || choices.isEmpty || pending.first?.isExample == true {
            return .preview(.question(agent == .claude ? pending + activity.codex.questions : activity.questions))
        }
        guard let first = choices.first else { return .page }
        if !hover, choices.count == 1, first.canNavigate { return .open(first) }
        return .preview(.sessions(agent, multiple: choices.count > 1))
    }

    /// Return false when the caller should keep its normal page navigation.
    static func interact(_ activity: AgentActivity, left: Bool, hover: Bool,
                         options: PanelOptions.Agents, show: (NotchCard) -> Void) -> Bool {
        switch action(activity, left: left, hover: hover, options: options,
                      sessions: AgentActivityMonitor.shared.snapshot.sessions) {
        case .page: return false
        case .preview(let card): show(card)
        case .open(let row):
            Task {
                if await open(row) { dismiss() } else { NSSound.beep() }
            }
        }
        return true
    }

    static func dismiss() { NotificationCenter.default.post(name:.init("NotchlyClose"),object:nil) }

    static func open(_ row: AgentLiveSession) async -> Bool {
        guard AgentActivityMonitor.shared.snapshot.sessions.contains(where: {
            $0.id == row.id && $0.agent == row.agent && $0.thread == row.thread &&
            $0.claudeID == row.claudeID && $0.origin == row.origin
        }) else { return false }
        if let host = row.origin?.host {
            guard AgentOrigin.process(host.pid)?.1 == host.started,
                  let app = NSRunningApplication(processIdentifier:host.pid), !app.isTerminated else { return false }
            if row.agent == .codex, app.bundleIdentifier == "com.openai.codex",
               let link = row.threadURL, let bundle = app.bundleURL,
               await openLink(link, in:bundle) { return true }
            if app.isHidden { app.unhide() }
            let raised = app.isActive || app.activate(options:[])
            if let project = row.origin?.project, AXIsProcessTrusted() {
                await Task.detached(priority:.userInitiated) { focus(host, project:project) }.value
            }
            return raised || app.isActive
        }
        guard row.canNavigate else { return false }
        return await openDefault(row.agent, link:row.threadURL)
    }

    static func openDefault(_ agent:Agent, link:URL?) async -> Bool {
        let id = agent == .codex ? "com.openai.codex" : "com.anthropic.claudefordesktop"
        guard let bundle = NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) else { return false }
        if let link { return await openLink(link,in:bundle) }
        return (try? await NSWorkspace.shared.openApplication(at:bundle,configuration:.init())) != nil
    }

    private static func openLink(_ link:URL,in bundle:URL) async -> Bool {
        guard link.scheme == "codex", link.host == "threads", UUID(uuidString:link.lastPathComponent) != nil else { return false }
        return (try? await NSWorkspace.shared.open([link],withApplicationAt:bundle,configuration:.init())) != nil
    }

    /// Read only window titles and native tab labels. Leave ambiguous matches
    /// alone and never synthesize keystrokes in a terminal.
    nonisolated private static func focus(_ host:AgentOrigin.Host,project:String) {
        guard AgentOrigin.process(host.pid)?.1 == host.started else { return }
        let app = AXUIElementCreateApplication(host.pid)
        AXUIElementSetMessagingTimeout(app,0.08)
        guard let windows:[AXUIElement] = WindowSystem.value(kAXWindowsAttribute,app),
              windows.count <= 32 else { return }
        let until = ProcessInfo.processInfo.systemUptime + 0.55
        var matches = [AXUIElement](), tabs = [(AXUIElement,AXUIElement)]()
        for window in windows {
            guard ProcessInfo.processInfo.systemUptime < until else { return }
            AXUIElementSetMessagingTimeout(window,0.06)
            let title:String = WindowSystem.value(kAXTitleAttribute,window) ?? ""
            if AgentOrigin.matches(title,project:project) { matches.append(window) }
            let items:[AXUIElement] = WindowSystem.value("AXTabs",window) ?? []
            guard items.count <= 48 else { return }
            for tab in items {
                guard ProcessInfo.processInfo.systemUptime < until else { return }
                AXUIElementSetMessagingTimeout(tab,0.05)
                let label:String = WindowSystem.value(kAXTitleAttribute,tab) ?? ""
                if AgentOrigin.matches(label,project:project) { tabs.append((window,tab)) }
            }
        }
        guard tabs.count <= 1, matches.count <= 1,
              AgentOrigin.process(host.pid)?.1 == host.started,
              NSRunningApplication(processIdentifier:host.pid)?.isActive == true,
              let target = tabs.first?.0 ?? matches.first else { return }
        if let match = matches.first, !CFEqual(match,target) { return }
        AXUIElementSetAttributeValue(target,kAXMinimizedAttribute as CFString,kCFBooleanFalse)
        AXUIElementPerformAction(target,kAXRaiseAction as CFString)
        if let tab = tabs.first?.1 { AXUIElementPerformAction(tab,kAXPressAction as CFString) }
    }
}
