import AppKit
import SwiftUI

@MainActor
final class AgentLedger:ObservableObject {
    @Published private(set) var totals:AgentTotals?
    @Published private(set) var updating = false
    private var read:Task<Void,Never>?
    private var last = Date.distantPast
    private var enabled = false
    private var providers = [Bool]()
    func use(_ active:Bool,options:PanelOptions.Agents) {
        enabled = active
        let choices = [options.codexActivity,options.claudeActivity]
        if choices != providers { totals = nil; providers = choices; last = .distantPast }
        if !active { read?.cancel(); read = nil; updating = false; return }
        if -last.timeIntervalSinceNow > 180 { refresh(days:1) }
    }
    func refresh(days:Int) {
        guard enabled,providers.count == 2,!updating else { return }
        let sources = providers
        updating = true
        read = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(240)) } catch { return }
            let result = Task.detached(priority:.background) {
                AgentTotals.read(home:FileManager.default.homeDirectoryForCurrentUser,at:Date(),days:days,includeCodex:sources[0],includeClaude:sources[1])
            }
            let value = await withTaskCancellationHandler { await result.value } onCancel:{ result.cancel() }
            guard let self,!Task.isCancelled else { return }
            last = Date(); totals = value; updating = false
        }
    }
}

struct DockAgentFace:View {
    @ObservedObject var hub:Hub
    @ObservedObject var agents:Agents
    @ObservedObject var ledger:AgentLedger
    let entry:DockEntry
    let size:CGSize
    let live:Bool
    private var u:CGFloat { min(size.width,size.height) }
    private var activity: AgentActivity { hub.liveActivity }
    private var choice:Agent { entry.options["agent"].flatMap(Agent.init(rawValue:)) ?? .codex }
    private var total:Int { activity.codex.count+activity.claude.count }
    private var windows:[AgentUsage.Window] { agents.usage[choice]?.windows ?? [] }

    var body:some View {
        switch entry.widget {
        case .usage:
            VStack(spacing:1) {
                Text(tr("СЬОГОДНІ","TODAY")).font(.system(size:u*0.18,weight:.semibold)).opacity(0.66)
                Text(ledger.totals?.days.last.map { $0.total.formatted(.number.notation(.compactName)) } ?? "—")
                    .font(.system(size:u*0.39,weight:.bold,design:.rounded))
            }.minimumScaleFactor(0.6).lineLimit(1)
        case .limit,.limits:
            let each = entry.widget == .limit ? [AgentUsage.limiting(windows,at:.now)].compactMap { $0 }:Array(windows.prefix(3))
            if each.isEmpty { mark(choice,.init()) }
            else {
                HStack(spacing:3) {
                    ForEach(each) { window in
                        let left = window.remaining(at:.now)
                        ZStack {
                            WidgetRing(value:left,color:left > 0.2 ? .mint:.orange,line:2.6)
                            Text("\(Int((left*100).rounded()))%")
                                .font(.system(size:u*0.23,weight:.semibold,design:.rounded)).minimumScaleFactor(0.46).lineLimit(1)
                                .padding(4)
                        }.aspectRatio(1,contentMode:.fit)
                    }
                }.frame(height:u*0.9)
            }
        case .sessions:
            HStack(spacing:5) {
                mark(.codex,activity.codex)
                mark(.claude,activity.claude)
            }
        default:
            ZStack(alignment:.bottomTrailing) {
                if activity.claude.asking || !activity.codex.visible && activity.claude.visible { mark(.claude,activity.claude) }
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
    @State private var failed = false
    private var activity:AgentActivity { hub.liveActivity }
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:11) {
                if item.widget == .usage { summary }
                if !activity.questions.isEmpty {
                    ForEach(activity.questions) { question in
                        Button { open(question.agent,question) } label: {
                            HStack(spacing:12) {
                                PixelQuestion(agent:question.agent,moves:true).frame(width:18,height:25)
                                Text(question.text ?? tr("Відкрити запит","View request")).lineLimit(4).multilineTextAlignment(.leading)
                                Spacer()
                                Image(systemName:"arrow.up.forward")
                            }.padding(11).frame(maxWidth:.infinity)
                                .background(AgentPixels.color(question.agent).opacity(0.14),in:RoundedRectangle(cornerRadius:14))
                        }.buttonStyle(.plain)
                    }
                }
                ForEach([Agent.codex,.claude],id:\.self) { agent in
                    let status = agent == .codex ? activity.codex:activity.claude
                    provider(agent,status)
                }
                if failed { Text(tr("Не вдалося відкрити програму.","Unable to open the app.")).foregroundStyle(.orange).font(.caption) }
                Button(tr("Налаштувати джерела…","Configure agent sources…")) { close(); hub.dock.displaySettings(.agents) }.buttonStyle(.link)
            }
        }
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
                    else if status.count > 0 { Text("\(status.count) "+tr("активні","running")).foregroundStyle(.mint) }
                    else if status.finished { Image(systemName:"checkmark.circle.fill").foregroundStyle(.mint) }
                    else { Text(tr("Очікування","Idle")).foregroundStyle(.secondary) }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if let usage = agents.usage[agent] {
                ForEach(usage.windows) { w in
                    VStack(alignment:.leading,spacing:4) {
                        HStack { Text(w.title); Spacer(); Text(w.left(at:.now)).fontWeight(.medium).monospacedDigit() }.font(.callout)
                        ProgressView(value:w.remaining(at:.now)).tint(w.remaining(at:.now) < 0.2 ? .orange:.mint)
                        if let reset = w.reset(from:.now) { Text(reset).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            } else if enabled { Text(tr("Ще немає даних про ліміти","No limit data yet")).font(.caption).foregroundStyle(.secondary) }
        }.padding(12).background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:14))
    }

    @ViewBuilder private var summary:some View {
        if let stats = ledger.totals {
            let high = max(1,stats.days.map(\.total).max() ?? 1)
            HStack {
                Text(tr("Сьогодні","Today")).font(.headline)
                Spacer()
                Text((stats.partial ? "≈ ":"")+(stats.days.last?.total ?? 0).formatted()+" "+tr("токенів","tokens"))
                    .font(.system(size:17,weight:.semibold,design:.rounded))
            }
            HStack(alignment:.bottom,spacing:3) {
                ForEach(stats.days) { day in
                    VStack(spacing:0) {
                        Rectangle().fill(AgentPixels.color(.claude)).frame(height:58*Double(day.claude)/Double(high))
                        Rectangle().fill(AgentPixels.color(.codex)).frame(height:58*Double(day.codex)/Double(high))
                        if day.total == 0 { Capsule().fill(.white.opacity(0.22)).frame(height:2) }
                    }.clipShape(RoundedRectangle(cornerRadius:3))
                        .help(day.date.formatted(date:.abbreviated,time:.omitted)+"   "+day.total.formatted())
                }
            }.frame(height:62,alignment:.bottom)
            if stats.partial { Text(tr("Неповні локальні журнали. Значення приблизні.","Partial local history. Figures are approximate.")).foregroundStyle(.secondary).font(.caption) }
        }
        HStack {
            Button(tr("Обчислити за 30 днів","Calculate 30 days")) { ledger.refresh(days:30) }.disabled(ledger.updating)
            if ledger.updating { ProgressView().controlSize(.small) }
        }
        Text(tr("Враховано лише лічильники у локальних сесіях, включно з кешованими токенами.",
                "Uses counters from local sessions, including cached tokens.")).font(.caption).foregroundStyle(.secondary)
    }
    private func open(_ agent:Agent,_ q:AgentQuestion?) {
        guard q?.isExample != true else { return }
        let workspace = NSWorkspace.shared
        let id = agent == .codex ? "com.openai.codex":"com.anthropic.claudefordesktop"
        guard let url = workspace.urlForApplication(withBundleIdentifier:id) else { failed = true; return }
        Task {
            do {
                if let link = q?.threadURL { _ = try await workspace.open([link],withApplicationAt:url,configuration:.init()) }
                else { _ = try await workspace.openApplication(at:url,configuration:.init()) }
                close()
            } catch { failed = true }
        }
    }
}
