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
    struct ClientStatus: Equatable {
        let name:String
        let symbol:String
        let count:Int
        let finished:Bool
    }
    var client:ClientStatus?
    var separateClient:ClientStatus? { codex.visible || claude.visible ? nil:client }
    var visible: Bool { codex.visible || claude.visible || client != nil }
    var completed: Bool { (codex.finished && !codex.asking) || (claude.finished && !claude.asking) }
    var both: Bool { codex.visible && claude.visible }
    var questions: [AgentQuestion] { codex.questions + claude.questions }

    /// A transient surface must revalidate its request immediately before
    /// drawing it. A session can ask twice or answer while a hover timer runs.
    func pending(_ expected:[AgentQuestion],showText:Bool) -> [AgentQuestion] {
        guard showText,let first = expected.first else { return [] }
        let live = first.agent == .claude ? claude.questions + codex.questions:questions
        guard live.contains(where:{ $0.id == first.id }) else { return [] }
        return live
    }
    mutating func protect(enabled:Bool,preview:Bool) {
        guard !enabled || !preview else { return }
        func safe(_ items:[AgentQuestion]) -> [AgentQuestion] {
            if !enabled { return [] }
            return items.map {
                AgentQuestion(agent:$0.agent,session:$0.session,call:$0.call,index:$0.index,
                              text:nil,permission:$0.permission)
            }
        }
        codex.questions = safe(codex.questions)
        claude.questions = safe(claude.questions)
    }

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
        if separateClient != nil { return 58 }
        if completed { return 86 }
        if !codex.windows.isEmpty || !claude.windows.isEmpty {
            return max(codex.count, claude.count) > 1 ? 76 : 55
        }
        if max(codex.count, claude.count) > 1 { return 47 }
        return visible ? 36 : 0
    }

    /// Two badges, a client or a completion already use both sides. Leave room
    /// beyond the right badge for a download, keeping the camera centered.
    var fillsStrip: Bool { both || completed || separateClient != nil }
    static let downloadSlot: CGFloat = 26

    func compactSide(downloading: Bool) -> CGFloat {
        side + (downloading && fillsStrip ? Self.downloadSlot : 0)
    }

    /// Called only for a compact strip with an active download.
    func downloadHit(_ offset: CGFloat, camera: CGFloat, playing: Bool) -> Bool {
        let edge = camera / 2
        if fillsStrip { return offset > edge + side }
        if offset < -edge { return !codex.visible && (!playing || claude.visible) }
        return offset > edge && !claude.visible
    }

    /// A finish uses both sides for the quota and checkmark. During work the free side stays interactive.
    func hit(_ offset: CGFloat, camera: CGFloat) -> Bool {
        guard abs(offset) >= camera / 2 else { return false }
        return separateClient != nil || completed || (offset < 0 ? codex.visible : claude.visible)
    }
}
