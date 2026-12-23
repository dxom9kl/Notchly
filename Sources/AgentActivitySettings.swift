import SwiftUI

struct AgentActivitySettings: SettingsPart {
    @ObservedObject var hub: Hub
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var replay = 0
    @State private var playing = false
    @State private var done = false
    @State private var checking = false
    @State private var checked = 0
    @State private var showCheck = false
    private var moves: Bool { !reduced && hub.options.behavior.animations }

    var body: some View {
        preview
        HStack {
            heading(tr("Активність у чолці", "Activity in the notch"))
            Spacer()
            Button {
                checking = true
                AgentActivityMonitor.shared.rescan {
                    checking = false
                    checked += 1
                }
            } label: {
                Label(showCheck ? tr("Сеанси оновлено", "Sessions refreshed") : tr("Оновити сеанси", "Refresh sessions"),
                      systemImage: showCheck ? "checkmark.circle.fill" : "arrow.clockwise")
            }.controlSize(.small).disabled(checking || !hub.options.agents.watchesActivity)
                .task(id: checked) {
                    guard checked > 0 else { return }
                    showCheck = true
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    showCheck = false
                }
        }
        group {
            provider(.codex, $hub.options.agents.codexActivity, hub.activity.codex)
            divider
            provider(.claude, $hub.options.agents.claudeActivity, hub.activity.claude)
            divider
            toggle(tr("Коли завдання виконано", "Show when a task finishes"), $hub.options.agents.showCompletion,
                   tr("Індикатор і галочка на три секунди.", "Show a green checkmark for three seconds."))
                .disabled(!hub.options.agents.watchesActivity)
        }
        Text(tr("Стежить за локальними сеансами Codex та Claude Code у програмах і терміналі. Звичайні чати не відстежуються. Текст розмов не зберігається й не надсилається.",
                "Tracks local Codex and Claude Code sessions in desktop apps and Terminal. Regular chats are excluded. Notchly never saves or sends conversation text."))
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
