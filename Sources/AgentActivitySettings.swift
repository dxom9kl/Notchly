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
    @State private var tryingQuestion = false
    private var moves: Bool { !reduced && hub.options.behavior.animations }

    var body: some View {
        preview
        HStack {
            heading("Agents Pro")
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
            provider(.codex, $hub.options.agents.codexActivity, hub.liveActivity.codex)
            divider
            provider(.claude, $hub.options.agents.claudeActivity, hub.liveActivity.claude)
            divider
            row(tr("Де показувати агентів", "Agent placement")) {
                Picker(tr("Агенти", "Agents"), selection: $hub.options.popups.agentEdge) {
                    Text(tr("Угорі", "Top")).tag(PanelOptions.Popups.Edge.top)
                    Text(tr("Унизу", "Bottom")).tag(PanelOptions.Popups.Edge.bottom)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 152)
            }
            divider
            row(tr("Запитання агентів", "Agent questions"),
                tr("Наведи на піксельний знак питання або натисни на нього. Під час показу екрана можна приховати текст.",
                   "Hover over the pixel question mark or click it. Choose Badge only to keep text private while sharing your screen.")) {
                Picker(tr("Запитання", "Questions"), selection: $hub.options.agents.questions) {
                    Text(tr("Вимкнено", "Off")).tag(PanelOptions.Agents.Questions.off)
                    Text(tr("Лише знак", "Badge only")).tag(PanelOptions.Agents.Questions.badge)
                    Text(tr("З текстом", "Show text")).tag(PanelOptions.Agents.Questions.preview)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }.disabled(!hub.options.agents.watchesActivity)
            divider
            toggle(tr("Проєкт і джерело", "Project and launch app", "Проект и источник запуска"),
                   $hub.options.agents.showProjects,
                   tr("Наведи на агента, щоб побачити папку й програму. Режим «Лише значок» приховує їх.",
                      "Hover over a badge to see the project folder and app. Badge only hides both.",
                      "Наведи на агента, чтобы увидеть папку и приложение. Режим «Только значок» скрывает их."))
                .disabled(hub.options.agents.questions == .badge)
            divider
            toggle(tr("Коли завдання виконано", "Show when a task finishes"), $hub.options.agents.showCompletion,
                   tr("Зелена галочка поруч із залишком ліміту.", "Show a green check next to the remaining limit.","Зелёная галочка рядом с остатком лимита."))
                .disabled(!hub.options.agents.watchesActivity)
            if hub.options.agents.showCompletion {
                divider
                row(tr("Тривалість","Duration","Длительность")) {
                    Picker("",selection:$hub.options.agents.seconds) {
                        ForEach([2,3,5,8],id:\.self) { n in
                            Text(String(n) + tr(" с"," s"," с")).tag(n)
                        }
                    }.labelsHidden().pickerStyle(.segmented).frame(width:190)
                }
            }
        }
        sessionSettings
        if hub.options.agents.sessionDetails { AgentConnections(hub:hub,relay:hub.relay) }
        Text(tr("Для локальних сеансів Codex і Claude Code у програмах та терміналі. Текст запитання доступний до відповіді лише в пам’яті Mac. Відповідай у застосунку агента. Звичайні чати не відстежуються.",
                "Tracks local Codex and Claude Code sessions in desktop apps and Terminal. Question previews stay in memory on this Mac until answered. Reply in the agent app. Regular chats are excluded."))
            .font(.system(size: 12)).foregroundStyle(secondaryText).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
    }

    private var sessionSettings:some View {
        group {
            row(tr("Перегляд сесій","Session display","Отображение сессий"),
                tr("Деталі показують стан та час сесій і підзадач. Без імен файлів і команд.",
                   "Details adds session states, activity times and child tasks. No filenames or commands.",
                   "В подробном режиме видны состояние, время активности и подзадачи. Имена файлов и команды скрыты.")) {
                Picker("",selection:$hub.options.agents.sessionDetails) {
                    Text(tr("Коротко","Summary","Кратко")).tag(false)
                    Text(tr("Докладно","Details","Подробно")).tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width:175)
            }
            divider
            row(tr("Перший у списку","First in list","Первый в списке")) {
                Picker("",selection:$hub.options.agents.claudeFirst) {
                    Text("Codex").tag(false)
                    Text("Claude Code").tag(true)
                }.labelsHidden().fixedSize()
            }
            divider
            row(tr("Звук сповіщення","Alert sound","Звуковой сигнал"),
                tr("Системний звук macOS. Нові сповіщення з інтервалом до секунди об’єднуються.",
                   "Uses the macOS alert. Events within one second share a sound.",
                   "Системный звук macOS. События в пределах секунды дают один сигнал.")) {
                Toggle(tr("Запитання","Questions","Вопросы"),isOn:$hub.options.agents.questionSound)
                    .disabled(hub.options.agents.questions == .off)
                Toggle(tr("Готово","Done","Готово"),isOn:$hub.options.agents.completionSound)
                    .disabled(!hub.options.agents.showCompletion)
            }
        }
    }

    private func provider(_ agent: Agent, _ enabled: Binding<Bool>, _ status: AgentActivity.Status) -> some View {
        let title = agent == .codex ? "Codex" : "Claude Code"
        return HStack(spacing: 11) {
            Group {
                if status.asking { PixelQuestion(agent: agent) }
                else { AgentPixels(agent: agent, moves: false) }
            }.frame(width: 17, height: 17)
                .padding(6).background(.black, in: .rect(cornerRadius: 8)).accessibilityHidden(true)
            Text(verbatim: title).font(.system(size: 13.5, weight: .medium))
            Spacer()
            if enabled.wrappedValue {
                Text(status.asking ? tr("Запитання · \(status.questions.count)","Questions · \(status.questions.count)","Вопросы · \(status.questions.count)") :
                     status.finished ? tr("Готово", "Done") : status.count == 0 ? tr("Очікування", "Idle") :
                        tr("Активні сеанси · \(status.count)","Active sessions · \(status.count)","Активные сессии · \(status.count)"))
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
                let bottom = hub.options.popups.agentEdge == .bottom
                AgentStrip(activity: activity, camera: bottom ? 0 : 139, side: 86, moves: moves && playing)
                    .frame(width: bottom ? 190 : 333, height: 38)
                    .background {
                        if bottom { Capsule().fill(.black) }
                        else { Island(radius: 15).fill(.black) }
                    }
                    .animation(moves ? Motion.page : nil, value: done)
                HStack(spacing: 9) {
                    Button { replay += 1 } label: {
                        Label(tr("Приклад роботи", "Preview activity"), systemImage: "play.fill")
                            .padding(.horizontal, 13).frame(height: 28).background(.white.opacity(0.13), in: Capsule())
                    }
                    Button {
                        hub.previewQuestion()
                        tryingQuestion = true
                    } label: {
                        HStack(spacing: 6) {
                            PixelQuestion(agent: .claude).frame(width: 13, height: 14)
                            Text(tryingQuestion ? (bottom ? tr("Наведи на знак унизу", "Hover over ? at the bottom") :
                                                        tr("Наведи на знак угорі", "Hover over ? at the top")) :
                                    tr("Приклад запитання", "Try a question"))
                        }.padding(.horizontal, 13).frame(height: 28).background(.white.opacity(0.13), in: Capsule())
                    }.task(id: tryingQuestion) {
                        guard tryingQuestion else { return }
                        do { try await Task.sleep(for: .seconds(15)) } catch { return }
                        tryingQuestion = false
                    }
                }.font(.system(size: 12, weight: .medium)).buttonStyle(SoftAction())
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
