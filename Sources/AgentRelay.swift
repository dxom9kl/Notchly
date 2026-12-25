import AppKit
import Combine
import SwiftUI

/// A separate opt-in for each external client. Listen only while a source
/// is enabled. The relay cannot initiate an action in any other application.
@MainActor
final class AgentRelay:ObservableObject {
    @Published private(set) var rows = [AgentInbox.Run]()
    @Published private(set) var badge:AgentActivity.ClientStatus?
    private let topic:Notification.Name
    private var observer:AnyCancellable?
    private var timer:Task<Void,Never>?
    private var sources = Set<String>()
    private var inbox = AgentInbox()
    private var last:(client:AgentClient,time:Date)?
    private var showFinish = false
    private var seconds = 3
    var onDone:(()->Void)?
    init(topic:Notification.Name = AgentHook.topic) { self.topic = topic }
    func configure(_ options:PanelOptions.Agents) {
        let allowed:Set<String> = options.sessionDetails
            ? options.clients.intersection(AgentClient.allCases.map(\.rawValue)):[]
        guard allowed != sources || showFinish != options.showCompletion || seconds != options.duration else { return }
        sources = allowed
        inbox.enable(allowed)
        seconds = options.duration
        showFinish = options.showCompletion
        if !showFinish || !sources.contains(last?.client.rawValue ?? "") { last = nil }
        if allowed.isEmpty { observer = nil }
        else if observer == nil {
            observer = DistributedNotificationCenter.default().publisher(for:topic)
                .receive(on:DispatchQueue.main)
                .sink { [weak self] note in
                    guard let data = note.userInfo?["event"] as? Data,data.count < 1024,
                          let signal = try? JSONDecoder().decode(AgentHook.self,from:data) else { return }
                    self?.apply(signal)
                }
        }
        reconcile()
    }
    func apply(_ signal:AgentHook) {
        let now = Date()
        if inbox.receive(signal,now:now),showFinish {
            last = (signal.client,now)
            onDone?()
        }
        reconcile(now)
    }
    private func reconcile(_ now:Date = .now) {
        timer?.cancel()
        timer = nil
        inbox.expire(now)
        if let last,now.timeIntervalSince(last.time) >= Double(seconds) { self.last = nil }
        let visible = inbox.sessions
        if visible != rows { rows = visible }
        let client = last?.client ?? visible.first?.signal.client
        let notice = client.map { client in
            AgentActivity.ClientStatus(name:client.name,symbol:client.symbol,count:visible.count,finished:last != nil)
        }
        if notice != badge { badge = notice }
        let finish = last?.time.addingTimeInterval(Double(seconds))
        if let target = [inbox.expires,finish].compactMap({ $0 }).min() {
            timer = Task { [weak self] in
                do { try await Task.sleep(for:.seconds(max(0.1,target.timeIntervalSinceNow))) } catch { return }
                self?.reconcile()
            }
        }
    }
    func wake() { if !rows.isEmpty || last != nil { reconcile() } }
    deinit { timer?.cancel() }
}

struct ClientTracker:View {
    let status:AgentActivity.ClientStatus
    var compact = false
    var body:some View {
        HStack(spacing:4) {
            Image(systemName:status.symbol)
                .font(.system(size:compact ? 13:16,weight:.semibold)).foregroundStyle(.cyan)
            if status.finished {
                Image(systemName:"checkmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white,.green)
            } else if status.count > 1 || !compact {
                Text(String(status.count)).font(.system(size:11.5,weight:.bold,design:.rounded)).monospacedDigit()
            }
        }.lineLimit(1).minimumScaleFactor(0.65)
            .accessibilityElement(children:.ignore)
            .accessibilityLabel(status.name)
            .accessibilityValue(status.finished ? tr("Готово","Done","Готово"):String(status.count))
    }
}

struct ClientRuns:View {
    let rows:[AgentInbox.Run]
    var body:some View {
        ForEach(rows) { row in
            HStack(spacing:10) {
                Image(systemName:row.signal.client.symbol).font(.system(size:17,weight:.medium))
                    .foregroundStyle(.cyan).frame(width:24)
                VStack(alignment:.leading,spacing:3) {
                    HStack {
                        Text(verbatim:row.signal.client.name).font(.headline)
                        Text("#"+String(row.id)).foregroundStyle(.secondary)
                    }
                    Text(tr("У роботі","Working","В работе")).font(.caption).foregroundStyle(.mint)
                }
                Spacer()
                Text(row.signal.at,style:.time).font(.caption).foregroundStyle(.secondary)
            }.padding(11).background(.cyan.opacity(0.09),in:.rect(cornerRadius:13))
        }
    }
}
