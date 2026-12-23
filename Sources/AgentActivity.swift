import Foundation

/// A completion can coexist with another running session of the same provider.
struct AgentActivity: Equatable {
    struct Status: Equatable {
        var count = 0
        var finished = false
        var windows: [AgentUsage.Window] = []
        var visible: Bool { count > 0 || finished }

        mutating func update(_ active: Int) {
            if active > count { finished = false }
            count = active
        }
    }

    var codex = Status()
    var claude = Status()
    var visible: Bool { codex.visible || claude.visible }
    var completed: Bool { codex.finished || claude.finished }
    var both: Bool { codex.visible && claude.visible }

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
