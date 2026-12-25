import SwiftUI

/// A small arc keeps the number legible, even on a Mac without a display cutout.
struct AgentQuota: View {
    let agent: Agent
    let status: AgentActivity.Status
    var ring = true

    var body: some View {
        TimelineView(.everyMinute) { tick in
            let now = tick.date
            if let window = AgentUsage.limiting(status.windows, at: now) {
                let fraction = window.remaining(at: now)
                let tint = fraction <= 0.10 ? obCoral : fraction <= 0.30 ? obAmber : AgentPixels.color(agent)
                let hint = [agent.name, window.title, window.left(at: now),
                            window.reset(from: now).map { tr("оновиться \($0)","resets \($0)","обновление \($0)") }]
                    .compactMap { $0 }.joined(separator: " · ")
                HStack(spacing: 4) {
                    if ring {
                        ZStack {
                            Circle().stroke(tint.opacity(0.28), lineWidth: 2.4)
                            Circle().trim(from: 0, to: fraction)
                                .stroke(tint.gradient, style: .init(lineWidth: 2.4, lineCap: .round))
                                .rotationEffect(.degrees(-90)).opacity(fraction > 0 ? 1 : 0)
                        }.frame(width: 11, height: 11).padding(1.5)
                    }
                    Text(verbatim: SystemLoad.percent(fraction))
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.8).contentTransition(.numericText(value: fraction))
                        .foregroundStyle(fraction <= 0.10 ? PopupInk(obCoral, light: 0xa12731) : PopupInk())
                }
                .accessibilityElement(children: .ignore).accessibilityLabel(hint).help(hint)
            } else if ring {
                Image(systemName: "sparkles").font(.system(size: 14, weight: .semibold))
                    .symbolRenderingMode(.palette).foregroundStyle(PopupInk(), AgentPixels.color(agent))
                    .accessibilityLabel(agent.name).help(agent.name)
            }
        }
    }
}

/// A second active agent or another status may occupy the opposite wing.
struct AgentBadge: View {
    let agent: Agent
    let status: AgentActivity.Status
    var showsQuota = false
    var moves = true

    var body: some View {
        let label = status.asking ? tr("Є запитання", "Question") :
            status.finished ? tr("Готово", "Done") : tr("Працює", "Working")
        HStack(spacing: 4) {
            Group {
                if status.asking {
                    PixelQuestion(agent: agent, moves: moves)
                } else {
                    AgentPixels(agent: agent, moves: moves && !status.finished)
                }
            }.frame(width: 17, height: 17).accessibilityLabel(agent.name + " · " + label)
            if status.finished && !status.asking {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(obGreen).transition(.scale(scale: 0.55).combined(with: .opacity))
                    .accessibilityHidden(true)
            }
            if status.count > (status.finished && !status.asking ? 0 : 1) {
                Text(verbatim: status.count > 99 ? "99+" : String(status.count))
                    .monospacedDigit().contentTransition(.numericText())
            }
            if showsQuota && !status.windows.isEmpty {
                AgentQuota(agent: agent, status: status, ring: false)
            }
        }
        .font(.system(size: 11.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.78)
        .foregroundStyle(PopupInk()).accessibilityElement(children: .combine)
        .animation(moves ? Motion.status : nil, value: status.asking)
    }
}

struct AgentStrip: View {
    let activity: AgentActivity
    let camera: CGFloat
    let side: CGFloat
    let moves: Bool
    var liveHamster = false

    var body: some View {
        HStack(spacing: 0) {
            if let client = activity.separateClient {
                ClientTracker(status:client).frame(width:side)
                Color.clear.frame(width:camera)
                Text(client.finished ? tr("Готово","Done","Готово"):client.name)
                    .font(.system(size:11.5,weight:.semibold,design:.rounded))
                    .lineLimit(1).minimumScaleFactor(0.61).frame(width:side)
            } else if activity.both {
                AgentBadge(agent: .codex, status: activity.codex, showsQuota: side >= 55, moves: moves)
                    .frame(width: side)
                Color.clear.frame(width: camera)
                AgentBadge(agent: .claude, status: activity.claude, showsQuota: side >= 55, moves: moves)
                    .frame(width: side)
            } else if !activity.completed {
                if activity.codex.visible {
                    AgentBadge(agent: .codex, status: activity.codex, moves: moves).frame(width: side)
                    Color.clear.frame(width: camera)
                    AgentQuota(agent: .codex, status: activity.codex).frame(width: side)
                } else {
                    AgentQuota(agent: .claude, status: activity.claude).frame(width: side)
                    Color.clear.frame(width: camera)
                    AgentBadge(agent: .claude, status: activity.claude, moves: moves).frame(width: side)
                }
            } else {
                let agent: Agent = activity.codex.visible ? .codex : .claude
                let status = activity.codex.visible ? activity.codex : activity.claude
                HStack(spacing: 4) {
                    AgentPixels(agent: agent, moves: moves && !status.finished).frame(width: 17, height: 17)
                        .accessibilityLabel(agent.name)
                    if liveHamster && side >= 82 {
                        LiveHamster(side: 21, mood: .happy, moves: moves)
                    }
                    if !status.windows.isEmpty && side >= 54 {
                        AgentQuota(agent: agent, status: status, ring: side >= 76 && !liveHamster)
                    }
                }.frame(width: side).help(agent.name)
                Color.clear.frame(width: camera)
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(obGreen).font(.system(size: 15))
                        .transition(.scale(scale: 0.55).combined(with: .opacity))
                    Text(tr("Готово", "Done"))
                    if status.count > 0 {
                        Text(verbatim: "+\(status.count)").monospacedDigit()
                            .accessibilityLabel(tr("Ще працюють · \(status.count)","Still working · \(status.count)","В работе · \(status.count)"))
                    }
                }.frame(width: side)
            }
        }
        .font(.system(size: 11.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.76)
        .foregroundStyle(PopupInk()).accessibilityElement(children: .combine)
    }
}
