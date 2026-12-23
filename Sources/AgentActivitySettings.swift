import SwiftUI

struct AgentActivitySettings: SettingsPart {
    @ObservedObject var hub: Hub
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var replay = 0
    @State private var playing = false
    @State private var done = false
    private var moves: Bool { !reduced && hub.options.behavior.animations }

    var body: some View {
        preview
        heading(tr("Активність у чолці", "Activity in the notch"))
        group {
            provider(.codex, $hub.options.agents.codexActivity, hub.activity.codex)
            divider
            provider(.claude, $hub.options.agents.claudeActivity, hub.activity.claude)
            divider
            toggle(tr("Коли завдання виконано", "Show when a task finishes"), $hub.options.agents.showCompletion,
                   tr("Індикатор і галочка на три секунди.", "Show a green checkmark for three seconds."))
                .disabled(!hub.options.agents.watchesActivity)
        }
        Text(tr("Читає події з локальних журналів сеансів. Текст розмов не зберігається й нікуди не надсилається.",
                "Uses local session logs to detect activity. Conversation text is never saved or sent by Notchly."))
            .font(.system(size: 12)).foregroundStyle(secondaryText).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
    }

    private func provider(_ agent: Agent, _ enabled: Binding<Bool>, _ status: AgentActivity.Status) -> some View {
        let title = agent == .codex ? "Codex" : "Claude Code"
        return HStack(spacing: 11) {
            AgentPixels(agent: agent, moves: false).frame(width: 17, height: 17)
                .padding(6).background(.black, in: .rect(cornerRadius: 8)).accessibilityHidden(true)
            Text(verbatim: title).font(.system(size: 13.5, weight: .medium))
            Spacer()
            if enabled.wrappedValue {
                Text(status.finished ? tr("Готово", "Done") : status.count == 0 ? tr("Очікування", "Idle") :
                        tr("Активні сеанси · \(status.count)", "Active sessions · \(status.count)"))
                    .font(.system(size: 12)).foregroundStyle(secondaryText)
            }
            Toggle(title, isOn: enabled).labelsHidden().accessibilityLabel(title).controlSize(.small)
        }.frame(minHeight: 48)
    }

    private var preview: some View {
        let example = [AgentUsage.Window(minutes: 300, share: 0.17, resets: nil)]
        let activity = done ? AgentActivity(codex: .init(finished: true, windows: example))
            : AgentActivity(codex: .init(count: 1, windows: example))
        return ZStack {
            Color(red: 0.056, green: 0.057, blue: 0.08)
            RadialGradient(colors: [AgentPixels.color(.codex).opacity(0.46), .clear], center: .init(x: 0.22, y: 0.1), startRadius: 0, endRadius: 260)
            RadialGradient(colors: [AgentPixels.color(.claude).opacity(0.36), .clear], center: .init(x: 0.84, y: 1.1), startRadius: 0, endRadius: 240)
            VStack(spacing: 19) {
                AgentStrip(activity: activity, camera: 139, side: 86, moves: moves && playing)
                    .frame(width: 333, height: 38).background(.black, in: Island(radius: 15))
                    .animation(moves ? Motion.page : nil, value: done)
                Button { replay += 1 } label: {
                    Label(tr("Переглянути приклад", "Preview activity"), systemImage: "play.fill")
                        .font(.system(size: 12, weight: .medium)).padding(.horizontal, 13).frame(height: 27)
                        .background(.white.opacity(0.13), in: Capsule())
                }.buttonStyle(SoftAction())
                Spacer(minLength: 0)
            }
        }
        .foregroundStyle(.white).frame(height: 105).clipShape(.rect(cornerRadius: 15))
        .task(id: replay) {
            done = false
            playing = true
            do { try await Task.sleep(for: .seconds(2.4)) } catch { return }
            playing = false
            done = true
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            done = false
        }
    }
}
