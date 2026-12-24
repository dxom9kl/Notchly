import AppKit
import SwiftUI

@MainActor
final class AgentLedger:ObservableObject {
    typealias Load = @Sendable (Date,Int,Bool,Bool) -> AgentTotals
    private let load:Load
    @Published private(set) var totals:AgentTotals?
    @Published private(set) var updating = false
    private var read:Task<Void,Never>?
    private var last = Date.distantPast
    private var enabled = false
    private var providers = [Bool]()
    private var sequence = 0

    init(load:@escaping Load = { date,days,codex,claude in
        AgentTotals.read(home:FileManager.default.homeDirectoryForCurrentUser,at:date,days:days,
                         includeCodex:codex,includeClaude:claude)
    }) { self.load = load }

    func use(_ active:Bool,options:PanelOptions.Agents) {
        let choices = [options.codexActivity,options.claudeActivity]
        enabled = active && choices.contains(true)
        if !enabled || choices != providers {
            sequence &+= 1
            read?.cancel()
            read = nil
            updating = false
        }
        if choices != providers {
            totals = nil
            providers = choices
            last = .distantPast
        }
        guard enabled else { return }
        if -last.timeIntervalSinceNow > 180 || !Calendar.current.isDateInToday(last) { refresh(days:1) }
    }

    func refresh(days:Int) {
        guard enabled,providers.count == 2,!updating else { return }
        let sources = providers
        sequence &+= 1
        let version = sequence
        updating = true
        read = Task { [weak self,load] in
            do { try await Task.sleep(for:.milliseconds(240)) } catch { return }
            let result = Task.detached(priority:.background) {
                load(Date(),days,sources[0],sources[1])
            }
            var value = await withTaskCancellationHandler { await result.value } onCancel:{ result.cancel() }
            guard let self,!Task.isCancelled,version == sequence,enabled,sources == providers else { return }
            // A refresh of today's widget must not erase a manually calculated month.
            if days == 1,let previous = totals { value.restoreHistory(from:previous) }
            if days >= 30 { value.calculatedMonth = true }
            last = Date(); totals = value; updating = false; read = nil
        }
    }

    deinit { read?.cancel() }
}

struct DockAgentFace:View {
    @ObservedObject var hub:Hub
    @ObservedObject var agents:Agents
    @ObservedObject var ledger:AgentLedger
    let entry:DockEntry
    let size:CGSize
    let live:Bool
    private var u:CGFloat { min(size.width,size.height) }
    /// At the side of the screen a wide tile stands upright.
    private var tall:Bool { size.height > size.width }
    private func row(_ spacing:CGFloat) -> AnyLayout { tall ? AnyLayout(VStackLayout(spacing:spacing)):AnyLayout(HStackLayout(spacing:spacing)) }
    private var activity: AgentActivity { hub.liveActivity }
    private var total:Int { activity.codex.count+activity.claude.count+(activity.client?.count ?? 0) }
    @ViewBuilder private func quota(_ now:Date) -> some View {
        let options = hub.options.agents
        let choice = QuotaChoice(options:entry.options,usage:agents.usage,now:now,hidden:options.hidden,
                                 multi:entry.widget == .limits,claudeFirst:options.claudeFirst)
        let age = agents.usage[choice.agent]?.age(at:now)
        if choice.windows.isEmpty {
            VStack(spacing:2) {
                Text(choice.agent.name).font(.system(size:u*0.21,weight:.medium)).opacity(0.7)
                Text(choice.balance?.text ?? "—").font(.system(size:u*0.32,weight:.semibold,design:.rounded))
            }.lineLimit(1).minimumScaleFactor(0.58)
        } else {
            let layout = row(3)
            layout {
                ForEach(choice.windows) { window in
                    let left = window.remaining(at:now)
                    ZStack {
                        WidgetRing(value:left,color:left > 0.2 ? .mint:.orange,line:2.6)
                        Text("\(Int((left*100).rounded()))%")
                            .font(.system(size:u*0.23,weight:.semibold,design:.rounded))
                            .minimumScaleFactor(0.46).lineLimit(1).padding(4)
                    }.aspectRatio(1,contentMode:.fit)
                        .accessibilityElement(children:.ignore)
                        .accessibilityLabel(choice.agent.name+" · "+window.title)
                        .accessibilityValue(window.left(at:now))
                }
            }.frame(width:tall ? u*0.9:nil,height:tall ? nil:u*0.9)
                .overlay(alignment:.topTrailing) {
                    if age != nil {
                        Image(systemName:"clock.fill").foregroundStyle(.secondary)
                            .font(.system(size:u*0.18)).background(.background,in:Circle())
                    }
                }.help(([choice.agent.name]+choice.windows.map { $0.title+" · "+$0.left(at:now) }+[age].compactMap { $0 }).joined(separator:"\n"))
        }
    }


    var body:some View {
        switch entry.widget {
        case .usage:
            VStack(spacing:1) {
                Text(tr("СЬОГОДНІ","TODAY")).font(.system(size:u*0.18,weight:.semibold)).opacity(0.66)
                Text(ledger.totals?.days.last.flatMap { $0.reported ? $0.total.formatted(.number.notation(.compactName)):nil } ?? "—")
                    .font(.system(size:u*0.39,weight:.bold,design:.rounded))
            }.minimumScaleFactor(0.6).lineLimit(1)
        case .limit,.limits:
            TimelineView(.everyMinute) { tick in quota(tick.date) }
        case .sessions:
            let layout = row(5)
            layout {
                if let client = activity.client { ClientTracker(status:client,compact:true) }
                mark(.codex,activity.codex)
                mark(.claude,activity.claude)
            }
        default:
            ZStack(alignment:.bottomTrailing) {
                if let client = activity.separateClient { ClientTracker(status:client,compact:true) }
                else if activity.claude.asking || !activity.codex.visible && activity.claude.visible { mark(.claude,activity.claude) }
                else { mark(.codex,activity.codex) }
                if total > 0 {
                    Text("\(total)").foregroundStyle(.white).font(.system(size:u*0.235,weight:.bold,design:.rounded))
                        .frame(minWidth:u*0.34,minHeight:u*0.34).background(.indigo,in:Capsule())
                }
            }
        }
    }
    private func mark(_ agent: Agent,_ status:AgentActivity.Status) -> some View {
        Group {
            if status.asking { PixelQuestion(agent:agent,moves:live) }
            else if status.finished && status.count == 0 { Image(systemName:"checkmark").font(.system(size:u*0.46,weight:.bold)).foregroundStyle(.mint) }
            else { AgentPixels(agent:agent,moves:live && status.count > 0).opacity(status.visible ? 1:0.62) }
        }.frame(width:u*0.66,height:u*0.7)
    }
}

struct DockAgentPanel:View {
    @ObservedObject var hub:Hub
    @ObservedObject var agents:Agents
    @ObservedObject var ledger:AgentLedger
    let item: DockEntry
    let close:()->Void
    private var choice:QuotaChoice {
        QuotaChoice(options:item.options,usage:agents.usage,now:.now,hidden:hub.options.agents.hidden,
                    multi:item.widget == .limits,claudeFirst:hub.options.agents.claudeFirst)
    }
    private var providers:[Agent] {
        let preferences = hub.options.agents
        let local:[Agent] = preferences.claudeFirst ? [.claude,.codex]:[.codex,.claude]
        let configured = agents.shown.filter(\.needsKey)
        let all = local + configured
        if [.limits,.limit].contains(item.widget) {
            return [choice.agent] + all.filter { $0 != choice.agent }
        }
        return all
    }
    @State private var opening = false
    @State private var waiting = false
    private func refresh() {
        guard !waiting else { return }
        waiting = true
        agents.restart()
        AgentActivityMonitor.shared.rescan {
            waiting = false
        }
    }
    @State private var failed = false
    private var activity:AgentActivity { hub.liveActivity }
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:11) {
                if item.widget == .usage { summary }
                if hub.options.agents.sessionDetails,item.widget == .sessions || item.widget == .agents {
                    ActiveSessionList(relay:hub.relay,claudeFirst:hub.options.agents.claudeFirst,close:close)
                }
                if !activity.questions.isEmpty,hub.options.agents.questions != .off {
                    ForEach(activity.questions) { question in
                        Button { open(question.agent,question) } label: {
                            HStack(spacing:12) {
                                PixelQuestion(agent:question.agent,moves:true).frame(width:18,height:25)
                                Text(hub.options.agents.questions == .preview ? question.prompt:tr("Відкрити запит","View request","Открыть запрос")).lineLimit(4).multilineTextAlignment(.leading)
                                Spacer()
                                Image(systemName:"arrow.up.forward")
                            }.padding(11).frame(maxWidth:.infinity)
                                .background(AgentPixels.color(question.agent).opacity(0.14),in:RoundedRectangle(cornerRadius:14))
                        }.buttonStyle(.plain)
                    }
                }
                ForEach(providers,id:\.self) { agent in
                    let status = agent == .codex ? activity.codex:activity.claude
                    if agent.needsKey { balance(agent) }
                    else { provider(agent,status) }
                }
                if failed { Text(tr("Не вдалося відкрити програму.","Unable to open the app.")).foregroundStyle(.orange).font(.caption) }
                HStack {
                    Button(tr("Налаштувати джерела…","Configure agent sources…","Настроить источники…")) { close(); hub.dock.displaySettings(.agents) }.buttonStyle(.link)
                    Spacer()
                    Button(action:refresh) { Image(systemName:"arrow.clockwise") }
                        .disabled(waiting).help(tr("Оновити","Refresh","Обновить"))
                }
            }
        }
    }

    private func balance(_ agent:Agent) -> some View {
        HStack {
            AgentIcon(agent:agent,side:22)
            Text(agent.name).font(.headline)
            Spacer()
            if hub.options.agents.hidden.contains(agent.rawValue) {
                Text(tr("Вимкнено","Off","Выключено")).foregroundStyle(.secondary)
            } else if let amount = agents.usage[agent]?.money {
                VStack(alignment:.trailing,spacing:3) {
                    Text(amount.text).monospacedDigit()
                    if let warning = agents.balanceWarning(agent) { Text(warning).font(.caption).foregroundStyle(.orange) }
                    else if let shown = agents.usage[agent]?.age(at:.now) { Text(shown).font(.caption).foregroundStyle(.secondary) }
                }
            } else if let warning = agents.balanceWarning(agent) { Text(warning).font(.caption).foregroundStyle(.orange) }
            else { Text("—").foregroundStyle(.secondary) }
            Button { agents.requestBalance(agent) } label: { Image(systemName:"arrow.clockwise") }
                .buttonStyle(.plain).disabled(!agents.shown.contains(agent) || agents.asking.contains(agent))
                .help(tr("Оновити баланс","Refresh balance","Обновить баланс"))
        }.padding(12).background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:14))
    }

    private func provider(_ agent:Agent,_ status:AgentActivity.Status) -> some View {
        let enabled = agent == .codex ? hub.options.agents.codexActivity:hub.options.agents.claudeActivity
        return VStack(spacing:9) {
            Button { open(agent,nil) } label: {
                HStack {
                    AgentPixels(agent:agent,moves:status.count > 0).frame(width:24,height:24)
                    Text(agent.name).font(.system(size:14,weight:.semibold,design:.rounded))
                    Spacer()
                    if !enabled { Text(tr("Вимкнено","Off")).foregroundStyle(.secondary) }
                    else if status.asking { Text(tr("Чекає на відповідь","Waiting for reply","Ждёт ответа")).foregroundStyle(.orange) }
                    else if status.count > 0 { Text("\(status.count) "+tr("активні","running")).foregroundStyle(.mint) }
                    else if status.finished { Image(systemName:"checkmark.circle.fill").foregroundStyle(.mint) }
                    else { Text(tr("Очікування","Idle")).foregroundStyle(.secondary) }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if let usage = agents.usage[agent],!hub.options.agents.hidden.contains(agent.rawValue) {
                ForEach(usage.windows) { w in
                    VStack(alignment:.leading,spacing:4) {
                        HStack { Text(w.title); Spacer(); Text(w.left(at:.now)).fontWeight(.medium).monospacedDigit() }.font(.callout)
                        ProgressView(value:w.remaining(at:.now)).tint(w.remaining(at:.now) < 0.2 ? .orange:.mint)
                        if let reset = w.reset(from:.now) { Text(reset).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                if let age = usage.age(at:.now) { Text(age).font(.caption).foregroundStyle(.secondary) }
            } else if enabled { Text(tr("Ще немає даних про ліміти","No limit data yet")).font(.caption).foregroundStyle(.secondary) }
        }.padding(12).background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:14))
    }

    @State private var inspecting:Date?
    @ViewBuilder private var summary:some View {
        if let stats = ledger.totals {
            let today = stats.days.last
            let day = stats.days.first { $0.date == inspecting } ?? today
            let missing = tr("Немає даних","No data","Нет данных")
            let dayTitle = (day == today) ? tr("Сьогодні","Today") :
                day?.date.formatted(.dateTime.locale(AppLanguage.current.locale).day().month()) ?? ""
            HStack {
                Text(dayTitle).font(.headline)
                Spacer()
                Text(day?.reported == true
                    ? (stats.partial ? "≈ ":"") + (day?.total ?? 0).formatted() + " " + tr("токенів","tokens","токенов")
                    : missing)
                    .font(.system(size:17,weight:.semibold,design:.rounded))
            }
            AgentTokenGraph(days:stats.days,inspecting:$inspecting,
                            style:item.options["chart"].flatMap(AgentTokenGraph.Form.init(rawValue:)) ?? .columns,
                            animate:hub.options.behavior.animations)
            HStack {
                breakdown(.codex,day?.codexReported == true ? day?.codex:nil)
                Spacer()
                breakdown(.claude,day?.claudeReported == true ? day?.claude:nil)
            }
            if let day { AgentModelTotals(day:day) }
            if let month = stats.month { AgentBudgetCard(budget:.init(item.options),month:month,partial:stats.partial) }
            if stats.partial { Text(tr("Неповні локальні журнали. Значення приблизні.","Partial local history. Figures are approximate.","Часть локальных данных недоступна. Итоги приблизительные.")).foregroundStyle(.secondary).font(.caption) }
        }
        HStack {
            Button(tr("За 30 днів і поточний місяць","Calculate 30 days & month","За 30 дней и текущий месяц")) { ledger.refresh(days:30) }.disabled(ledger.updating)
            if ledger.updating { ProgressView().controlSize(.small) }
        }
        Text(tr("Враховано лише лічильники у локальних сесіях, включно з кешованими токенами.",
                "Uses counters from local sessions, including cached tokens.")).font(.caption).foregroundStyle(.secondary)
    }
    private func breakdown(_ agent:Agent,_ count:Int?) -> some View {
        HStack(spacing:5) {
            Circle().fill(AgentPixels.color(agent)).frame(width:7,height:7)
            Text(agent.name)
            Text(count?.formatted() ?? "—").monospacedDigit().foregroundStyle(.secondary)
        }.font(.caption).lineLimit(1)
    }

    private func open(_ agent:Agent,_ q:AgentQuestion?) {
        guard q?.isExample != true,!opening else { return }
        let workspace = NSWorkspace.shared
        let id = agent == .codex ? "com.openai.codex":"com.anthropic.claudefordesktop"
        guard let url = workspace.urlForApplication(withBundleIdentifier:id) else { failed = true; return }
        opening = true
        Task {
            defer { opening = false }
            do {
                if let link = q?.threadURL { _ = try await workspace.open([link],withApplicationAt:url,configuration:.init()) }
                else { _ = try await workspace.openApplication(at:url,configuration:.init()) }
                close()
            } catch { failed = true }
        }
    }
}
