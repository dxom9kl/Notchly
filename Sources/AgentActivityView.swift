import SwiftUI

/// Used beside the camera, in the open panel and in the Settings preview.
struct AgentBadge: View {
    let agent: Agent
    let status: AgentActivity.Status
    var named = false
    var moves = true

    var body: some View {
        let label = status.finished ? tr("Готово", "Done") : tr("Працює", "Working")
        HStack(spacing: 4) {
            if status.finished {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(obGreen).transition(.scale(scale: 0.55).combined(with: .opacity))
            } else {
                AgentPixels(agent: agent, moves: moves).frame(width: 17, height: 17)
            }
            if named { Text(verbatim: agent.name) }
            if status.count > (status.finished ? 0 : 1) {
                Text(verbatim: status.count > 99 ? "99+" : String(status.count))
                    .monospacedDigit().contentTransition(.numericText())
            }
        }
        .font(.system(size: 11.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.78)
        .foregroundStyle(.white).accessibilityElement(children: .ignore)
        .accessibilityLabel(agent.name + " · " + label + (status.count > 0 ? " · \(status.count)" : ""))
        .help(agent.name + " · " + label)
    }
}

struct AgentStrip: View {
    let activity: AgentActivity
    let camera: CGFloat
    let side: CGFloat
    let moves: Bool

    var body: some View {
        HStack(spacing: 0) {
            if activity.both {
                AgentBadge(agent: .codex, status: activity.codex, named: side >= 62, moves: moves)
                    .frame(width: side)
                Color.clear.frame(width: camera)
                AgentBadge(agent: .claude, status: activity.claude, named: side >= 62, moves: moves)
                    .frame(width: side)
            } else {
                let agent: Agent = activity.codex.visible ? .codex : .claude
                let status = activity.codex.visible ? activity.codex : activity.claude
                HStack(spacing: 5) {
                    AgentPixels(agent: agent, moves: moves && !status.finished).frame(width: 17, height: 17)
                    Text(verbatim: agent.name)
                }.frame(width: side)
                Color.clear.frame(width: camera)
                HStack(spacing: 4) {
                    if status.finished {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(obGreen).font(.system(size: 15))
                            .transition(.scale(scale: 0.55).combined(with: .opacity))
                        Text(tr("Готово", "Done"))
                        if status.count > 0 {
                            Text(verbatim: "+\(status.count)").monospacedDigit()
                                .accessibilityLabel(tr("Ще працюють · \(status.count)", "Still working · \(status.count)"))
                        }
                    } else {
                        Text(tr("Працює", "Working"))
                        if status.count > 1 { Text(verbatim: "\(status.count)").monospacedDigit() }
                    }
                }.frame(width: side)
            }
        }
        .font(.system(size: 11.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.76)
        .foregroundStyle(.white).accessibilityElement(children: .combine)
    }
}
