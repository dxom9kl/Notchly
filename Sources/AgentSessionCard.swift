import SwiftUI

struct AgentSessionCard: View {
    let agent: Agent
    let multiple: Bool
    let still: Bool
    @ObservedObject private var source = AgentActivityMonitor.shared

    static func size(multiple: Bool) -> CGSize {
        CGSize(width: 312, height: multiple ? 110 : 62)
    }

    var body: some View {
        AgentProjectCard(rows: source.snapshot.sessions.filter { $0.isProject(for: agent) },
                         multiple: multiple, still: still)
    }
}

struct AgentProjectCard: View {
    let rows: [AgentLiveSession]
    let multiple: Bool
    let still: Bool
    private let ambiguous: Set<Int>

    init(rows: [AgentLiveSession], multiple: Bool, still: Bool = true) {
        self.rows = rows
        self.multiple = multiple
        self.still = still
        // Only show the session number when two destinations look the same.
        if rows.count > 1 {
            let groups = Dictionary(grouping: rows) { [$0.projectLabel, $0.launchName] }
            ambiguous = Set(groups.values.filter { $0.count > 1 }.flatMap { $0.map(\.id) })
        } else { ambiguous = [] }
    }

    @State private var opening: Int?
    @State private var failed: Int?
    @State private var hovered: Int?
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let size = AgentSessionCard.size(multiple: multiple)
        // The notch and Dock both supply their own surface and rounded edges.
        Group {
            if rows.count > 1 {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { row in
                            entry(row)
                                .overlay(alignment: .bottom) {
                                    if row.id != rows.last?.id {
                                        Rectangle().fill(PopupInk().opacity(0.11))
                                            .frame(height: 0.5).padding(.leading, 52).padding(.trailing, 20)
                                    }
                                }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            } else if let row = rows.first {
                entry(row)
            }
        }
        .foregroundStyle(PopupInk())
        .frame(width: size.width, height: size.height - 12)
        .padding(.top, 4).padding(.bottom, 8)
    }

    private func entry(_ row: AgentLiveSession) -> some View {
        let active = hovered == row.id
        let retry = failed == row.id
        let motion = !still && !reduced
        let mark: CGFloat = multiple ? 21 : 26
        let source = row.launchName
        let detail = source.hasPrefix(row.provider + " ") || source == row.provider ? source : row.provider + " · " + source
        let subtitle = retry ? tr("Не вдалося відкрити", "Couldn’t open", "Не удалось открыть") : detail
        return Button {
            opening = row.id
            failed = nil
            Task { @MainActor in
                defer { opening = nil }
                if await AgentNavigator.open(row) { AgentNavigator.dismiss() }
                else { failed = row.id }
            }
        } label: {
            HStack(spacing: 11) {
                Group {
                    if row.state == .running {
                        AgentPixels(agent: row.agent, moves: motion && active)
                    } else {
                        PixelQuestion(agent: row.agent, moves: motion && active)
                    }
                }
                .frame(width: mark, height: mark)
                .allowsHitTesting(false).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(verbatim: row.projectLabel)
                            .font(.system(size: multiple ? 14 : 16, weight: .semibold, design: .rounded))
                        if ambiguous.contains(row.id) {
                            Text(verbatim: "#\(row.id)").font(.caption.monospacedDigit()).opacity(0.56)
                        }
                    }
                    Text(verbatim: subtitle)
                        .font(.system(size: 11.5, weight: .medium, design: .rounded))
                        .foregroundStyle(PopupInk().opacity(0.68))
                }
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                if opening == row.id {
                    ProgressView().controlSize(.small).frame(width: 16, height: 16)
                } else {
                    Image(systemName: !row.canNavigate ? "exclamationmark.circle" : retry ? "arrow.clockwise" : "arrow.up.right")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 16, height: 16)
                        .opacity(active ? 0.96 : 0.5)
                        .offset(x: active && motion && row.canNavigate ? 1 : 0, y: active && motion && row.canNavigate ? -1 : 0)
                        .animation(motion ? .easeOut(duration: 0.16) : nil, value: active)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 20)
            .frame(height: multiple ? 49 : 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(opening != nil)
        .onHover { inside in
            if inside { hovered = row.id } else if hovered == row.id { hovered = nil }
        }
        .help(row.canNavigate ? tr("Відкрити сеанс", "Open session", "Открыть сессию")
              : tr("Не вдалося знайти вікно. Онови сеанси в налаштуваннях.",
                   "Window not found. Refresh sessions in Settings.",
                   "Окно не найдено. Обнови сессии в настройках."))
        .accessibilityValue(row.state == .permission ? tr("Запит дозволу", "Permission requested", "Запрос разрешения")
                            : row.state == .question ? tr("Запитання", "Question", "Вопрос")
                            : tr("Працює", "Working", "Работает"))
        .accessibilityHint(tr("Відкрити сеанс", "Open session", "Открыть сессию"))
    }
}

/// The expanded panel has one hit area on either side of the physical camera.
struct AgentStripTarget: View {
    let hub: Hub
    let left: Bool
    @State private var hovering = false

    var body: some View {
        Button {
            if !interact(hover: false) { hub.showActivity() }
        } label: {
            Color.clear.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(hub.activity.provider(left: left)?.name ?? hub.activity.client?.name ?? "")
        .onHover { hovering = $0 }
        .task(id: hovering) {
            guard hovering, hub.options.behavior.hover else { return }
            do { try await Task.sleep(for: .seconds(hub.options.behavior.openMS / 1000)) } catch { return }
            guard !Task.isCancelled, hub.open, hub.options.behavior.hover else { return }
            _ = interact(hover: true)
        }
    }

    @MainActor private func interact(hover: Bool) -> Bool {
        AgentNavigator.interact(hub.activity, left: left, hover: hover, options: hub.options.agents, show: hub.showCard)
    }
}
