import AppKit
import SwiftUI

extension AgentQuestion {
    static var example: Self {
        .init(agent: .claude, session: "", call: "demo", index: 0,
              text: tr("Який вигляд залишити для меню?", "Which menu bar style should I keep?"))
    }
    var isExample: Bool { session.isEmpty && call == "demo" }
    var prompt: String {
        if let text { return text }
        if permission { return tr("Дозволити дію в Claude Code?", "Allow this action in Claude Code?") }
        return tr("Відкрити запитання в \(agent.name)?","Open the question in \(agent.name)?","Открыть вопрос в \(agent.name)?")
    }
}

/// This is a preview, not a second approval dialog. The only outbound action
/// activates the original application, with a validated thread ID if available.
struct AgentQuestionCard: View {
    static let size = CGSize(width: 410, height: 146)
    let questions: [AgentQuestion]
    let still: Bool
    var liveHamster = true
    @ObservedObject private var monitor = AgentActivityMonitor.shared
    @State private var selected: String?
    @State private var failed = false
    @State private var opening = false

    var body: some View {
        let index = questions.firstIndex { $0.id == selected } ?? 0
        if questions.indices.contains(index) {
            let question = questions[index]
            let accent = question.agent == .codex ? obBlue : Color(red: 1, green: 0.62, blue: 0.41)
            let accentInk = PopupInk(accent, light: question.agent == .codex ? 0x1c4c98 : 0x913a18)
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(accent.opacity(0.13)).frame(width: 78, height: 78)
                    if liveHamster { LiveHamster(side: 69, mood: .curious, moves: !still) }
                    else { Hamster(side: 69, headOnly: true) }
                    PixelQuestion(agent: question.agent, moves: !still)
                        .frame(width: 18, height: 19).padding(5).background(ink, in: Circle())
                        .overlay(Circle().stroke(accent.opacity(0.4), lineWidth: 1))
                        .offset(x: 27, y: -25)
                }.accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Text(verbatim: question.agent == .codex ? "Codex" : "Claude Code")
                            .font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(accentInk)
                        if let row = monitor.snapshot.sessions.first(where: { $0.matches(question) }), row.origin != nil {
                            Text(verbatim: row.projectLabel + " · " + row.launchName)
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(PopupInk().opacity(0.78))
                                .truncationMode(.middle)
                        }
                        if question.isExample {
                            Text(tr("Приклад", "Preview"))
                                .font(.system(size: 11.5, weight: .medium)).foregroundStyle(PopupInk().opacity(0.6))
                        }
                        Spacer(minLength: 0)
                        if questions.count > 1 {
                            step(-1, index: index)
                            Text(verbatim: "\(index + 1)/\(questions.count)")
                                .font(.system(size: 11.5, weight: .medium)).monospacedDigit()
                                .foregroundStyle(PopupInk().opacity(0.8))
                            step(1, index: index)
                        }
                    }.frame(height: 24)
                    let prompt = Text(verbatim: question.prompt)
                        .fixedSize(horizontal: false, vertical: true)
                        .font(.system(size: 16, weight: .medium, design: .rounded))
                        .lineSpacing(1).lineLimit(nil).frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundStyle(PopupInk())
                    ViewThatFits(in: .vertical) {
                        prompt
                        ScrollView(.vertical) { prompt.padding(.trailing, 8) }
                            .scrollIndicatorsFlash(onAppear: true)
                    }.id(question.id).frame(maxHeight: 60).fixedSize(horizontal: false, vertical: true)
                    if question.isExample {
                        Label(tr("Відповідь у застосунку агента", "Reply in the agent app"), systemImage: "arrow.up.forward")
                            .foregroundStyle(PopupInk().opacity(0.68)).frame(height: 27)
                    } else {
                        Button { open(question) } label: {
                            HStack(spacing: 5) {
                                Text(actionTitle(question))
                                Image(systemName: failed ? "arrow.clockwise" : "arrow.up.forward")
                                    .font(.system(size: 10.5, weight: .bold))
                            }.padding(.horizontal, 11).frame(height: 27)
                                .foregroundStyle(accentInk).background(accent.opacity(0.14), in: Capsule())
                        }.buttonStyle(SoftAction()).disabled(opening)
                    }
                }.font(.system(size: 12.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.78)
            }
            .padding(.horizontal, 21).padding(.top, 7).padding(.bottom, 16)
            .frame(width: Self.size.width, height: Self.size.height)
            .onChange(of: question.id) { _, _ in failed = false }
        }
    }

    private func step(_ direction: Int, index: Int) -> some View {
        Button {
            let next = (index + direction + questions.count) % questions.count
            selected = questions[next].id
        } label: {
            Image(systemName: direction > 0 ? "chevron.right" : "chevron.left")
                .font(.system(size: 10.5, weight: .bold)).frame(width: 24, height: 24)
                .foregroundStyle(PopupInk()).background(PopupInk().opacity(0.1), in: Circle())
        }
        .accessibilityLabel(direction > 0 ? tr("Наступне запитання", "Next question") : tr("Попереднє запитання", "Previous question"))
        .buttonStyle(SoftAction())
    }

    private func actionTitle(_ question: AgentQuestion) -> String {
        if failed { return tr("Не вдалося відкрити · Повторити", "Couldn’t open · Retry") }
        if question.threadURL != nil { return tr("Відкрити сеанс", "Open session") }
        return tr("Відкрити \(question.agent.name)","Open \(question.agent.name)","Открыть \(question.agent.name)")
    }

    @MainActor
    private func open(_ question: AgentQuestion) {
        guard !question.isExample else { return }
        let row = monitor.snapshot.sessions.first { $0.matches(question) }
        opening = true
        Task { @MainActor in
            defer { opening = false }
            let ok: Bool
            if let row { ok = await AgentNavigator.open(row) }
            else { ok = await AgentNavigator.openDefault(question.agent, link: question.threadURL) }
            if ok { AgentNavigator.dismiss() }
            else { failed = true }
        }
    }
}
