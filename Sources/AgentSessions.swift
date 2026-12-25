import SwiftUI
import AppKit

/// Both surfaces observe the single activity scan. The switcher never infers
/// a task from an ordinary chat or mirrors an answer into another app.
struct ActiveSessionList:View {
    @ObservedObject var relay:AgentRelay
    let claudeFirst:Bool
    let close:()->Void
    @ObservedObject private var source = AgentActivityMonitor.shared

    var body:some View {
        AgentSessions(rows:source.snapshot.sessions,claudeFirst:claudeFirst,close:close,external:relay.rows)
    }
}

struct AgentSessions:View {
    let rows:[AgentLiveSession]
    let claudeFirst:Bool
    let close:()->Void
    @Environment(\.accessibilityReduceMotion) private var quiet
    var external:[AgentInbox.Run] = []
    @State private var filter = 0
    @State private var opening:Int?
    @State private var failed:Int?
    @State private var hidden = Set<Int>()
    private var providers:[Agent] { claudeFirst ? [.claude,.codex]:[.codex,.claude] }
    private func accepts(_ row:AgentLiveSession) -> Bool {
        switch filter {
        case 1:return row.state == .running
        case 2:return row.state != .running
        default:return true
        }
    }
    private var sessions:[AgentLiveSession] {
        providers.flatMap { provider in
            rows.filter { $0.agent == provider && $0.parent == nil && accepts($0) }.sorted { a,b in
                if (a.state == .running) != (b.state == .running) { return b.state == .running }
                return a.id < b.id
            }
        }
    }
    private var empty:String {
        if filter == 2 { return tr("Немає запитань","No pending questions","Нет вопросов") }
        return tr("Активних сесій немає","No active sessions","Активных сессий нет")
    }

    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            Picker("",selection:$filter) {
                Text(tr("Усі","All","Все")).tag(0)
                Text(tr("У роботі","Working","В работе")).tag(1)
                Text(tr("Запитання","Questions","Вопросы")).tag(2)
            }.labelsHidden().pickerStyle(.segmented)
            let parents = sessions
            if filter != 2 { ClientRuns(rows:external) }
            if parents.isEmpty && (filter == 2 || external.isEmpty) {
                Text(empty).font(.callout).foregroundStyle(.secondary).frame(maxWidth:.infinity).padding(.vertical,10)
            } else {
                ForEach(parents) { item in
                    let children = rows.filter { $0.parent == item.id }
                    VStack(alignment:.leading,spacing:5) {
                        entry(item)
                        if !children.isEmpty {
                            branch(item.id,children)
                        }
                    }.padding(11)
                        .background(AgentPixels.color(item.agent).opacity(0.12),in:RoundedRectangle(cornerRadius:13))
                        .overlay(RoundedRectangle(cornerRadius:13).strokeBorder(.white.opacity(0.05)))
                }
            }
        }.animation(quiet ? nil:.snappy(duration:0.22),value:filter)
    }

    private func branch(_ parent:Int,_ children:[AgentLiveSession]) -> some View {
        let folded = hidden.contains(parent)
        return VStack(alignment:.leading,spacing:7) {
            Button {
                withAnimation(quiet ? nil:.smooth(duration:0.2)) {
                    if folded { hidden.remove(parent) } else { hidden.insert(parent) }
                }
            } label: {
                HStack(spacing:6) {
                    Image(systemName:folded ? "chevron.right":"chevron.down").font(.caption2.bold())
                    Text(tr("Підзадачі","Subtasks","Подзадачи"))
                    Text(String(children.count)).monospacedDigit()
                }.foregroundStyle(.secondary).font(.caption)
            }.buttonStyle(.plain)
            if !folded {
                ForEach(children) { child in
                    HStack(spacing:12) {
                        Image(systemName:"arrow.turn.down.right").foregroundStyle(.tertiary)
                        entry(child)
                    }
                }
            }
        }.padding(.leading,9)
    }

    private func title(_ state:AgentLiveSession.State) -> String {
        switch state {
        case .running:tr("У роботі","Working","В работе")
        case .question:tr("Чекає на відповідь","Waiting for reply","Ждёт ответа")
        case .permission:tr("Запит дозволу","Permission request","Запрос разрешения")
        }
    }
    private func entry(_ row:AgentLiveSession) -> some View {
        let asking = row.state != .running
        return Button { open(row) } label: {
            HStack(spacing:10) {
                if asking {
                    PixelQuestion(agent:row.agent,moves:!quiet).frame(width:23,height:23)
                } else {
                    AgentPixels(agent:row.agent,moves:false).frame(width:21,height:21)
                }
                VStack(alignment:.leading,spacing:4) {
                    HStack(spacing:7) {
                        Text(row.agent == .claude ? "Claude Code":row.agent.name)
                            .font(.system(size:13.5,weight:.semibold,design:.rounded))
                        Text("#"+String(row.id)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    HStack(spacing:5) {
                        Text(title(row.state)).foregroundStyle(asking ? .orange:.mint)
                        Text("·").foregroundStyle(.secondary)
                        Text(row.updated,style:.time).foregroundStyle(.secondary).monospacedDigit()
                    }.font(.caption)
                }.lineLimit(1)
                Spacer()
                if opening == row.id { ProgressView().controlSize(.small) }
                else if failed == row.id { Image(systemName:"exclamationmark.circle").foregroundStyle(.orange) }
                else { Image(systemName:"arrow.up.right").font(.system(size:12,weight:.medium)).foregroundStyle(.secondary) }
            }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(opening != nil)
            .keySpot("agents.session.\(row.id)",round:13) { open(row) }
            .help(row.threadURL == nil ? tr("Відкрити програму","Open app","Открыть приложение"):tr("Відкрити сеанс","Open session","Открыть сессию"))
    }
    private func open(_ row:AgentLiveSession) {
        guard opening == nil,rows.contains(row) else { return }
        let finder = NSWorkspace.shared
        let id = row.agent == .codex ? "com.openai.codex":"com.anthropic.claudefordesktop"
        guard let app = finder.urlForApplication(withBundleIdentifier:id) else { failed = row.id;return }
        opening = row.id
        failed = nil
        Task { @MainActor in
            defer { opening = nil }
            do {
                if let url = row.threadURL {
                    _ = try await finder.open([url],withApplicationAt:app,configuration:.init())
                } else {
                    _ = try await finder.openApplication(at:app,configuration:.init())
                }
                close()
            } catch { failed = row.id }
        }
    }
}
