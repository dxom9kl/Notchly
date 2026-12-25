import AppKit
import SwiftUI

/// The icon of the agent's own app if it is on this Mac, otherwise a letter.
struct AgentIcon: View {
    let agent: Agent
    let side: CGFloat
    @State private var picture: NSImage?
    private static var ready: [Agent: NSImage] = [:]

    var body: some View {
        Group {
            if let picture = picture ?? Self.ready[agent] {
                Image(nsImage: picture).resizable().interpolation(.high)
            } else {
                Text(verbatim: String(agent.name.prefix(1))).font(.system(size: side * 0.52, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    .frame(width: side * 0.82, height: side * 0.82)
                    .background(color.gradient, in: .rect(cornerRadius: side * 0.22))
            }
        }
        .frame(width: side, height: side).accessibilityHidden(true)
        .task(id: agent) {
            guard Self.ready[agent] == nil else { return }
            let apps = bundles
            // The service that draws icons can be slow.
            let found = await Task.detached(priority: .userInitiated) { () -> NSImage? in
                apps.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first.map { AppCatalog.drawn(NSWorkspace.shared.icon(forFile: $0.path)) }
            }.value
            guard let found else { return }
            Self.ready[agent] = found
            picture = found
        }
    }

    private var bundles: [String] {
        switch agent {
        case .claude: ["com.anthropic.claudefordesktop"]
        case .codex: ["com.openai.codex", "com.openai.chat"]
        default: []
        }
    }
    private var color: Color {
        switch agent {
        case .claude: Color(red: 0.85, green: 0.47, blue: 0.34)
        case .codex: Color(white: 0.32)
        case .deepseek: Color(red: 0.30, green: 0.42, blue: 0.99)
        case .kimi: Color(red: 0.13, green: 0.55, blue: 0.95)
        case .minimax: Color(red: 0.93, green: 0.28, blue: 0.42)
        case .openrouter: Color(red: 0.45, green: 0.39, blue: 0.90)
        }
    }
}

/// The colored arc is the budget still available.
struct LimitRing: View {
    let remaining: Double
    var side: CGFloat = 66
    var line: CGFloat = 6.5
    var still = false
    @State private var drawn = 0.0

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.13), lineWidth: line)
            Circle().trim(from: 0, to: max(0.004, drawn))
                .stroke(AgentUsage.color(1 - remaining).gradient, style: StrokeStyle(lineWidth: line, lineCap: .round)).rotationEffect(.degrees(-90))
                .opacity(drawn > 0.002 ? 1 : 0)
            Text(verbatim: SystemLoad.percent(remaining)).font(.system(size: side * 0.26, weight: .semibold, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8).contentTransition(.numericText(value: remaining))
        }
        .padding(line / 2).frame(width: side, height: side)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(tr("Залишок", "Remaining")).accessibilityValue(SystemLoad.percent(remaining))
        .onAppear { withAnimation(still ? nil : .smooth(duration: 0.46)) { drawn = remaining } }
        .onChange(of: remaining) { _, new in withAnimation(still ? nil : .smooth(duration: 0.32)) { drawn = new } }
    }
}

/// The limits of all agents. One or two get big cards with rings, more of them share a list.
struct AgentsPage: View {
    @State private var showSessions = false
    @ObservedObject var agents: Agents
    @ObservedObject var hub: Hub

    var body: some View {
        if hub.options.agents.sessionDetails {
            VStack(spacing:7) {
                Picker("",selection:$showSessions) {
                    Text(tr("Ліміти","Limits","Лимиты")).tag(false)
                    Text(tr("Сесії","Sessions","Сессии")).tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width:252)
                    .keySpot("agents.view",first:true,round:7) { showSessions.toggle() }
                if showSessions {
                    ScrollView {
                        ActiveSessionList(relay:hub.relay,claudeFirst:hub.options.agents.claudeFirst) {
                            NotificationCenter.default.post(name:.init("NotchlyClose"),object:nil)
                        }
                    }
                } else { limits }
            }.frame(width:466,height:SectionID.agents.contentHeight)
                .onAppear { if hub.liveActivity.visible { showSessions = true } }
        } else {
            limits.frame(width:466,height:SectionID.agents.contentHeight)
        }
    }
    private var limits:some View {
        // The minute matters for resets and for the age of the numbers.
        TimelineView(.everyMinute) { moment in
            let shown = agents.shown
            Group {
                if shown.isEmpty {
                    empty
                } else if shown.count <= 2 {
                    HStack(spacing: 8) {
                        ForEach(shown) { AgentCard(agents: agents, agent: $0, now: moment.date, still: !hub.options.behavior.animations) }
                        if shown.count == 1 { more.frame(maxWidth: .infinity, maxHeight: .infinity) }
                    }
                } else {
                    ScrollView {
                        LazyVGrid(columns: [.init(.flexible(), spacing: 8), .init(.flexible())], spacing: 8) {
                            ForEach(shown) { AgentTile(agents: agents, agent: $0, now: moment.date) }
                            if !shown.count.isMultiple(of: 2) { more.frame(height: AgentTile.height) }
                        }
                    }.scrollIndicators(.never)
                }
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
    }

    private var empty: some View {
        VStack(spacing: 9) {
            Image(systemName: SectionID.agents.glyph).font(.system(size: 26, weight: .medium)).foregroundStyle(obLilac)
            Text(tr("Скільки лишилось у твоїх ШІ-агентів", "What your AI agents have left")).font(.system(size: 15, weight: .semibold))
            Text(tr("Claude Code і Codex з’являться самі, решту можна додати.", "Claude Code and Codex appear by themselves. You can add others."))
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.66))
            Button(action: settings) {
                Label(tr("Додати агента", "Add an agent"), systemImage: "plus").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 14).frame(height: 30).background(.white, in: Capsule())
            }.buttonStyle(SoftAction()).keySpot("agents.first", round: 15, act: settings).padding(.top, 3)
        }
    }

    private var more: some View {
        Button(action: settings) {
            VStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 17, weight: .semibold)).foregroundStyle(obLilac)
                Text(tr("Додати агента", "Add an agent")).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.72))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.2), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
        }.buttonStyle(SoftAction()).keySpot("agents.more", round: 14, act: settings)
    }

    private func settings() {
        hub.settingsPage = .agents
        hub.openSettings()
    }
}

/// The name of the agent and how old its numbers are.
private struct AgentHead: View {
    let agent: Agent
    let usage: AgentUsage?
    let now: Date

    var body: some View {
        HStack(spacing: 6) {
            AgentIcon(agent: agent, side: 20)
            Text(verbatim: agent.name).font(.system(size: 13, weight: .semibold))
            Spacer(minLength: 4)
            if let age = usage?.age(at: now) {
                Text(age).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                    .help(tr("Коли агент востаннє повідомив свої цифри", "When the agent last reported its numbers"))
            }
        }.lineLimit(1)
    }
}

private struct AgentCard: View {
    @ObservedObject var agents: Agents
    let agent: Agent
    let now: Date
    let still: Bool
    @State private var failed = false

    var body: some View {
        let usage = agents.usage[agent]
        VStack(spacing: 0) {
            AgentHead(agent: agent, usage: usage, now: now)
            Spacer(minLength: 0)
            if let usage, !usage.windows.isEmpty {
                HStack(spacing: 6) {
                    ForEach(usage.windows.prefix(2)) { window in
                        VStack(spacing: 6) {
                            LimitRing(remaining: window.remaining(at: now), still: still)
                            VStack(spacing: 1) {
                                Text(window.title + " · " + tr("залишок", "left")).font(.system(size: 11.5, weight: .semibold)).minimumScaleFactor(0.78)
                                Text(window.reset(from: now).map { tr("оновиться \($0)","resets \($0)","обновление \($0)") } ?? (window.resets == nil ? " " : tr("оновлено", "reset")))
                                    .font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.58)).minimumScaleFactor(0.85)
                            }.lineLimit(1)
                        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
                    }
                }
            } else if let money = usage?.money {
                VStack(spacing: 4) {
                    Text(verbatim: money.text).font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit().contentTransition(.numericText(value: money.left))
                        .foregroundStyle(money.left > 0 ? .white : obCoral).lineLimit(1).minimumScaleFactor(0.6)
                    Text(agents.balanceWarning(agent) ?? tr("на рахунку", "on the account")).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.74))
                }
            } else { nothing }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity).tile()
    }

    @ViewBuilder private var nothing: some View {
        if agent == .claude, !agents.claudeLinked {
            VStack(spacing: 9) {
                Text(failed ? tr("Файл налаштувань Claude Code не читається, тож я його не змінював.", "The settings file of Claude Code can’t be read, so it wasn’t changed.")
                     : tr("Notchly додасть у Claude маленький плагін, і він передаватиме відсотки. Ключі не потрібні.", "Notchly adds a small plugin to Claude that passes the percentages on. No keys are needed."))
                    .font(.system(size: 11.5)).foregroundStyle(failed ? obCoral : .white.opacity(0.68)).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button { failed = !agents.linkClaude(true) } label: {
                    Text(tr("Під’єднати Claude", "Connect Claude")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 12).frame(height: 25).background(obLilac, in: Capsule())
                }.buttonStyle(SoftAction()).help(tr("Плагін видно в налаштуваннях Claude, і там його можна вимкнути", "Claude lists the plugin in its settings, where it can be turned off"))
                    .keySpot("agents.link", round: 13) { failed = !agents.linkClaude(true) }
            }
        } else {
            AgentNote(agents: agents, agent: agent).font(.system(size: 11.5)).multilineTextAlignment(.center)
        }
    }
}

/// Why there are no numbers yet.
struct AgentNote: View {
    @ObservedObject var agents: Agents
    let agent: Agent

    var body: some View {
        Text(words).foregroundStyle(agents.failures[agent] == .key ? obCoral : .white.opacity(0.66)).fixedSize(horizontal: false, vertical: true)
    }

    private var words: String {
        switch agents.failures[agent] {
        case .key: return tr("Ключ не підходить. Перевір його в налаштуваннях.", "The key doesn’t work. Check it in Settings.")
        case .offline: return tr("Немає з’єднання із сервісом.", "The service can’t be reached.")
        case .answer: return tr("Сервіс не сказав залишок.", "The service didn’t tell the balance.")
        case nil: break
        }
        switch agent {
        case .claude: return tr("Почни нову розмову на вкладці Code у Claude. Відсотки з’являться після першої відповіді.", "Start a new chat on the Code tab of Claude. The percentages appear after the first answer.")
        case .codex: return tr("Ліміти з’являться після наступної відповіді Codex.", "The limits appear after the next answer of Codex.")
        default: return tr("Питаю сервіс…", "Asking the service…")
        }
    }
}

/// A smaller card for a long list.
private struct AgentTile: View {
    /// Low enough for a third row to look out from below.
    static let height: CGFloat = 71
    @ObservedObject var agents: Agents
    let agent: Agent
    let now: Date

    var body: some View {
        let usage = agents.usage[agent]
        VStack(alignment: .leading, spacing: 0) {
            AgentHead(agent: agent, usage: usage, now: now)
            Spacer(minLength: 2)
            if let usage, !usage.windows.isEmpty {
                VStack(spacing: 3) {
                    ForEach(usage.windows.prefix(2)) { window in
                        let remaining = window.remaining(at: now)
                        HStack(spacing: 6) {
                            Text(window.title).foregroundStyle(.white.opacity(0.66)).frame(width: 50, alignment: .leading)
                            GeometryReader { place in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(.white.opacity(0.13))
                                    Capsule().fill(AgentUsage.color(window.used(at: now))).frame(width: place.size.width * remaining)
                                }
                            }.frame(height: 5)
                            Text(window.left(at: now)).monospacedDigit().minimumScaleFactor(0.8).frame(width: 76, alignment: .trailing)
                        }
                        .help(window.reset(from: now).map { tr("Оновиться \($0)","Resets \($0)","Обновление \($0)") } ?? window.left(at: now))
                        .accessibilityElement(children: .combine)
                    }
                }.font(.system(size: 10.5, weight: .medium)).lineLimit(1)
            } else if let money = usage?.money {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: money.text).font(.system(size: 21, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(money.left > 0 ? .white : obCoral)
                    Text(agents.balanceWarning(agent) ?? tr("на рахунку", "on the account")).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.58))
                }.lineLimit(1)
            } else if agent == .claude, !agents.claudeLinked {
                Text(tr("Під’єднай Claude у налаштуваннях, щоб бачити відсотки.", "Connect Claude in Settings to see the percentages.")).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.62))
            } else { AgentNote(agents: agents, agent: agent).font(.system(size: 10.5)).lineLimit(2) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11).padding(.vertical, 7).frame(height: Self.height)
        .tile()
    }
}

/// Drops out of the notch when a limit is almost used up, gone or back.
struct AgentNewsCard: View {
    let news: AgentReminder.News
    let still: Bool
    @State private var done = false

    var body: some View {
        let back = news.kind == .back, share = news.window.remaining(at: Date())
        HStack(spacing: 14) {
            ZStack {
                Circle().stroke(PopupInk().opacity(0.13), lineWidth: 4)
                Circle().trim(from: 0, to: done ? share : 0)
                    .stroke(back ? AnyShapeStyle(obGreen) : AnyShapeStyle(AgentUsage.color(news.window.share)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90)).opacity(share > 0 ? 1 : 0)
                AgentIcon(agent: news.agent, side: 40)
            }
            .frame(width: 62, height: 62)
            .overlay(alignment: .bottomTrailing) {
                if back {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 19, weight: .bold)).symbolRenderingMode(.palette)
                        .foregroundStyle(.black, obGreen).background(.black, in: Circle().inset(by: -2)).scaleEffect(done ? 1 : 0.1).opacity(done ? 1 : 0)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14.5, weight: .semibold))
                Text(note).font(.system(size: 11.5, weight: .medium)).foregroundStyle(PopupInk().opacity(0.66))
            }.lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 4)
            if !back {
                Text(verbatim: SystemLoad.percent(share)).font(.system(size: 23, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(PopupInk(AgentUsage.color(news.window.share)))
            }
        }
        .padding(.horizontal, 28).padding(.bottom, 12)
        .frame(width: ChargeCard.size.width, height: ChargeCard.size.height)
        .accessibilityElement(children: .combine)
        .onAppear { withAnimation(still ? nil : .smooth(duration: 0.8).delay(0.25)) { done = true } }
    }

    private var title: String {
        let name = news.agent.name
        switch news.kind {
        case .low: return tr("\(name) · залишилося мало","\(name) · Low remaining limit","\(name) · Скоро закончится лимит")
        case .out: return tr("\(name) · ліміт вичерпано","\(name) · Limit reached","\(name) · Лимит исчерпан")
        case .back: return tr("\(name) · ліміт оновився","\(name) · Limit reset","\(name) · Лимит обновлён")
        }
    }
    private var note: String {
        let length = news.window.title
        guard news.kind != .back, let reset = news.window.reset(from: Date()) else { return length }
        return length + " · " + tr("оновиться \(reset)","resets \(reset)","обновление \(reset)")
    }
}
