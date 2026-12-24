import Foundation

/// A completion can coexist with another running session of the same provider.
struct AgentActivity: Equatable {
    struct Status: Equatable {
        var count = 0
        var finished = false
        var windows: [AgentUsage.Window] = []
        var questions: [AgentQuestion] = []
        var asking: Bool { !questions.isEmpty }
        var visible: Bool { count > 0 || finished || asking }

        mutating func update(_ active: Int) {
            if active > count { finished = false }
            count = active
        }
    }

    var codex = Status()
    var claude = Status()
    var visible: Bool { codex.visible || claude.visible }
    var completed: Bool { (codex.finished && !codex.asking) || (claude.finished && !claude.asking) }
    var both: Bool { codex.visible && claude.visible }
    var questions: [AgentQuestion] { codex.questions + claude.questions }

    func asking(at offset: CGFloat, camera: CGFloat) -> Agent? {
        guard abs(offset) >= camera / 2 else { return nil }
        if offset < 0, codex.asking { return .codex }
        if offset >= 0, claude.asking { return .claude }
        return nil
    }

    mutating func showLimits(_ usage: [Agent: AgentUsage]) {
        codex.windows = codex.visible ? usage[.codex]?.windows ?? [] : []
        claude.windows = claude.visible ? usage[.claude]?.windows ?? [] : []
    }

    var side: CGFloat {
        if completed { return 86 }
        if !codex.windows.isEmpty || !claude.windows.isEmpty {
            return max(codex.count, claude.count) > 1 ? 76 : 55
        }
        if max(codex.count, claude.count) > 1 { return 47 }
        return visible ? 36 : 0
    }

    /// A finish uses both sides for the quota and checkmark. During work the free side stays interactive.
    func hit(_ offset: CGFloat, camera: CGFloat) -> Bool {
        guard abs(offset) >= camera / 2 else { return false }
        return completed || (offset < 0 ? codex.visible : claude.visible)
    }
}
