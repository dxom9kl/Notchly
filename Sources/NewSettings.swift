import AppKit
import SwiftUI

/// The bubble for files: how to call it and what it does afterwards.
struct BubbleSettings: SettingsPart {
    @ObservedObject var hub: Hub

    var body: some View {
        BubbleLesson(animated: hub.options.behavior.animations)
        group {
            toggle(tr("Викликати струшуванням", "Shake to call"), $hub.options.bubble.enabled,
                   tr("Тягнеш файли й швидко водиш мишкою туди-сюди, і бульбашка з’являється поруч.",
                      "Drag files and quickly move the mouse back and forth. The bubble appears beside it."))
            divider
            row(tr("Сила струшування", "Shake strength")) {
                Picker(tr("Сила струшування", "Shake strength"), selection: $hub.options.bubble.shake) {
                    Text(tr("Легко", "Light")).tag(PanelOptions.Bubble.Shake.light)
                    Text(tr("Звичайно", "Normal")).tag(PanelOptions.Bubble.Shake.normal)
                    Text(tr("Сильно", "Strong")).tag(PanelOptions.Bubble.Shake.strong)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 250)
            }.disabled(!hub.options.bubble.enabled).opacity(hub.options.bubble.enabled ? 1 : 0.45)
        }
        group {
            toggle(tr("Лишати файли в бульбашці", "Keep the files in the bubble"), $hub.options.bubble.keeps,
                   tr("Зручно, коли той самий файл треба надіслати кільком людям. Інакше бульбашка зникає, щойно файли забрали.",
                      "Handy when the same file goes to several people. Otherwise the bubble leaves as soon as the files are taken."))
        }
    }
}

/// Shows the gesture: a file, a shake, a bubble.
private struct BubbleLesson: View {
    let animated: Bool
    @State private var plays = 0

    private struct Scene {
        var x = -120.0, y = 34.0, bubble = 0.0, file = 1.0, swallow = 1.0
    }

    var body: some View {
        ZStack {
            Backdrop()
            KeyframeAnimator(initialValue: Scene(), trigger: plays) { scene in
                ZStack {
                    ZStack {
                        Circle().fill(.white.opacity(0.10))
                        Circle().strokeBorder(LinearGradient(colors: [.white, obLilac, .white.opacity(0.4)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.4)
                        Image(systemName: scene.file > 0.5 ? "tray.and.arrow.down.fill" : "doc.richtext.fill").font(.system(size: 21, weight: .medium))
                    }
                    .frame(width: 70, height: 70).scaleEffect(scene.bubble * scene.swallow).opacity(min(1, scene.bubble * 2)).offset(x: 86, y: -22)
                    ZStack(alignment: .topLeading) {
                        Image(systemName: "doc.richtext.fill").font(.system(size: 31)).foregroundStyle(obLilac).scaleEffect(scene.file).opacity(scene.file)
                        Image(nsImage: NSCursor.arrow.image).offset(x: 17, y: 22)
                    }.offset(x: scene.x, y: scene.y)
                }
            } keyframes: { _ in
                KeyframeTrack(\.x) {
                    CubicKeyframe(-20, duration: 0.7)
                    for side in [24.0, -30, 24, -30, 0] { CubicKeyframe(side, duration: 0.11) }
                    LinearKeyframe(0, duration: 0.45)
                    CubicKeyframe(84, duration: 0.5)
                    LinearKeyframe(84, duration: 1.1)
                }
                KeyframeTrack(\.y) {
                    CubicKeyframe(16, duration: 0.7)
                    LinearKeyframe(16, duration: 1)
                    CubicKeyframe(-20, duration: 0.5)
                    LinearKeyframe(-20, duration: 1.1)
                }
                KeyframeTrack(\.bubble) {
                    LinearKeyframe(0, duration: 1.2)
                    SpringKeyframe(1, duration: 2.1, spring: .init(response: 0.4, dampingRatio: 0.6))
                }
                KeyframeTrack(\.file) {
                    LinearKeyframe(1, duration: 2.2)
                    CubicKeyframe(0, duration: 0.14)
                }
                KeyframeTrack(\.swallow) {
                    LinearKeyframe(1, duration: 2.3)
                    CubicKeyframe(1.18, duration: 0.09)
                    SpringKeyframe(1, duration: 0.9, spring: .init(response: 0.28, dampingRatio: 0.4))
                }
            }
            Button { plays += 1 } label: {
                Label(tr("Показати", "Show me"), systemImage: "play.fill").font(.system(size: 11.5, weight: .semibold)).padding(.horizontal, 11).frame(height: 25)
                    .background(.black.opacity(0.4), in: Capsule())
            }.buttonStyle(SoftAction()).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(12)
        }
        .frame(height: 164).clipShape(.rect(cornerRadius: 16))
        .onAppear { if animated { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { plays += 1 } } }
    }
}

/// Which agents to show, and the keys of those that tell their balance only with one.
struct AgentSettings: SettingsPart {
    @ObservedObject var hub: Hub
    @ObservedObject var agents: Agents
    @State private var failed = false

    var body: some View {
        group {
            ForEach(Agent.allCases.filter { !$0.needsKey }) { agent in
                if agent != Agent.allCases.first { divider }
                line(agent, agents.found.contains(agent) ? status(agent) : tr("Не знайдено на цьому Mac.", "Not found on this Mac.")) {
                    if agent == .claude, agents.found.contains(.claude) {
                        Button(agents.claudeLinked ? tr("Від’єднати", "Disconnect") : tr("Під’єднати", "Connect")) {
                            failed = !agents.linkClaude(!agents.claudeLinked)
                        }
                    }
                    if agents.found.contains(agent) { visibility(agent) }
                }
            }
            if failed {
                Label(tr("Файл налаштувань Claude Code не читається, тож я його не змінював.", "The settings file of Claude Code can’t be read, so it wasn’t changed."), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(.orange).padding(.bottom, 12)
            }
        }
        group {
            ForEach(Agent.allCases.filter(\.needsKey)) { agent in
                if agent != Agent.allCases.first(where: \.needsKey) { divider }
                if agents.found.contains(agent) {
                    line(agent, status(agent)) {
                        Button { agents.setKey(nil, for: agent) } label: { Image(systemName: "trash") }
                            .help(tr("Видалити ключ", "Delete the key")).accessibilityLabel(tr("Видалити ключ \(agent.name)", "Delete the key of \(agent.name)"))
                        visibility(agent)
                    }
                } else { AgentKeyRow(agents: agents, agent: agent) }
            }
        }
        group {
            toggle(tr("Повідомляти про ліміти", "News about limits"), $hub.options.agents.cards,
                   tr("Картка випадає з чолки, коли ліміт майже вичерпано, вичерпано й коли він оновився.",
                      "A card drops out of the notch when a limit is almost used up, gone or back."))
            divider
            toggle(tr("Сесії Claude Code у чолці", "Claude Code sessions in the notch"), $hub.options.agents.sessions,
                   tr("Біля камери видно, що Claude працює або чекає на тебе, а картка каже, коли він закінчив. Клік відкриває термінал цієї сесії. Потрібен під’єднаний Claude.",
                      "Beside the camera you see when Claude works or waits for you, and a card tells when it is done. A click opens the terminal of that session. Claude has to be connected."))
        }
        Text(tr("Ліміти Claude і Codex Notchly читає з файлів на цьому Mac. Про сесії плагін записує лише папку проєкту, що робить сесія і в якій програмі вона відкрита. Запити, відповіді й код лишаються в Claude. Ключі зберігаються у В’язці ключів, і кожен іде лише до свого сервісу.",
                "Notchly reads the limits of Claude and Codex from files on this Mac. About sessions the plugin writes down only the project folder, what the session does and the app it runs in. The prompts, the answers and the code stay in Claude. The keys stay in the Keychain, and each one goes only to its own service."))
            .font(.system(size: 12)).foregroundStyle(secondaryText).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 3)
    }

    private func line<Control: View>(_ agent: Agent, _ note: String, @ViewBuilder _ control: () -> Control) -> some View {
        HStack(spacing: 11) {
            AgentIcon(agent: agent, side: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: agent.name).font(.system(size: 13.5, weight: .medium))
                Text(note).font(.system(size: 12)).foregroundStyle(agents.failures[agent] == .key ? obCoral : secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            control()
        }.padding(.vertical, 9).frame(minHeight: 54)
    }

    private func visibility(_ agent: Agent) -> some View {
        Toggle(agent.name, isOn: Binding(get: { !hub.options.agents.hidden.contains(agent.rawValue) }, set: { shown in
            if shown { hub.options.agents.hidden.remove(agent.rawValue) } else { hub.options.agents.hidden.insert(agent.rawValue) }
        })).labelsHidden().controlSize(.small).help(tr("Показувати на сторінці", "Show on the page"))
    }

    private func status(_ agent: Agent) -> String {
        let now = Date()
        if let usage = agents.usage[agent] {
            if let money = usage.money { return tr("На рахунку \(money.text)", "\(money.text) on the account") }
            return usage.windows.map { "\($0.title): \(SystemLoad.percent($0.used(at: now)))" }.joined(separator: "  ·  ")
        }
        switch agents.failures[agent] {
        case .key: return tr("Ключ не підходить.", "The key doesn’t work.")
        case .offline: return tr("Немає з’єднання із сервісом.", "The service can’t be reached.")
        case .answer: return tr("Сервіс не сказав залишок.", "The service didn’t tell the balance.")
        case nil: break
        }
        if agent == .claude {
            return agents.claudeLinked ? tr("Почни нову розмову на вкладці Code у Claude. Відсотки з’являться після першої відповіді.", "Start a new chat on the Code tab of Claude. The percentages appear after the first answer.")
                : tr("Notchly додасть у Claude маленький плагін, який передає відсотки й стан сесій. Ключі не потрібні.",
                     "Notchly adds a small plugin to Claude that passes the percentages and the state of sessions on. No keys are needed.")
        }
        return agent.needsKey ? tr("Питаю сервіс…", "Asking the service…") : tr("Ліміти з’являться після наступної відповіді.", "The limits appear after the next answer.")
    }
}

/// A service that is not connected yet, with a place for its key.
private struct AgentKeyRow: View {
    @ObservedObject var agents: Agents
    let agent: Agent
    @State private var key = ""
    @State private var wrong = false

    var body: some View {
        HStack(spacing: 11) {
            AgentIcon(agent: agent, side: 32)
            Text(verbatim: agent.name).font(.system(size: 13.5, weight: .medium)).frame(width: 92, alignment: .leading)
            SecureField(tr("Ключ API", "API key"), text: $key).textFieldStyle(.roundedBorder).onSubmit(save)
                .overlay { if wrong { RoundedRectangle(cornerRadius: 6).strokeBorder(obCoral, lineWidth: 1.5) } }
                .onChange(of: key) { wrong = false }
            Button(tr("Додати", "Add"), action: save).disabled(key.isEmpty)
            if let page { Link(destination: page) { Image(systemName: "arrow.up.right") }.help(tr("Де взяти ключ", "Where to get a key")).accessibilityLabel(tr("Де взяти ключ \(agent.name)", "Where to get a key for \(agent.name)")) }
        }.frame(minHeight: 54)
    }

    private func save() {
        wrong = !agents.setKey(key, for: agent)
        if !wrong { key = "" }
    }

    private var page: URL? {
        switch agent {
        case .deepseek: URL(string: "https://platform.deepseek.com/api_keys")
        case .kimi: URL(string: "https://platform.kimi.ai/console/api-keys")
        case .minimax: URL(string: "https://platform.minimax.io")
        case .openrouter: URL(string: "https://openrouter.ai/settings/keys")
        case .claude, .codex: nil
        }
    }
}
