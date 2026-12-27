import AppKit

/// A visible test surface without ordering a real window onto the user's screen.
private final class HamsterWindow: NSWindow {
    var showing = true
    override var occlusionState: NSWindow.OcclusionState { showing ? [.visible] : [] }
}

@main
@MainActor
struct LiveHamsterTests {
    static func main() {
        _ = NSApplication.shared
        var activity = AgentActivity()
        precondition(HamsterMood.current(activity, playing: false) == .idle)
        precondition(HamsterMood.current(activity, playing: true) == .music)
        activity.claude.update(1)
        precondition(HamsterMood.current(activity, playing: true) == .working)
        activity.codex.finished = true
        precondition(HamsterMood.current(activity, playing: true) == .happy)
        activity.claude.questions = [.init(agent: .claude, session: "test", call: "one", index: 0, text: nil)]
        precondition(HamsterMood.current(activity, playing: true) == .curious)

        let window = HamsterWindow(contentRect: NSRect(x: 0, y: 0, width: 84, height: 84),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        let face = LiveHamster.Face()
        window.contentView = face
        func layers(_ root: CALayer) -> [CALayer] {
            [root] + (root.sublayers ?? []).flatMap(layers)
        }
        func motions() -> [CAAnimation] {
            layers(face.layer!).flatMap { layer in
                (layer.animationKeys() ?? []).compactMap { layer.animation(forKey: $0) }
            }
        }
        for side: CGFloat in [84, 22, 69] {
            face.frame.size = .init(width: side, height: side)
            face.layoutSubtreeIfNeeded()
            for mood in HamsterMood.allCases {
                face.update(mood: mood, moves: false)
                precondition(motions().isEmpty)
                let before = layers(face.layer!)
                precondition(before.count < 80 && before.count > 10)
                face.update(mood: mood, moves: true)
                precondition(layers(face.layer!) == before)
                if !ProcessInfo.processInfo.isLowPowerModeEnabled {
                    let active = motions()
                    precondition(!active.isEmpty && active.count < 16)
                    let paths = active.compactMap { ($0 as? CAPropertyAnimation)?.keyPath }
                    if mood == .happy { precondition(paths.filter { $0 == "transform.rotation.z" }.count >= 3) }
                    if mood == .idle && side >= 34 {
                        precondition(paths.filter { $0 == "position.x" }.count == 4)
                    }
                    for case let animation as CAKeyframeAnimation in active {
                        precondition(animation.duration >= 0.5 && animation.repeatCount == .infinity)
                        if let times = animation.keyTimes { precondition(times.count == animation.values?.count) }
                    }
                }
                window.showing = false
                NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
                precondition(motions().isEmpty)
                window.showing = true
                NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
            }
        }
        let matrix = AgentPixels.Matrix()
        window.contentView = matrix
        matrix.update(agent:.codex, moving:true)
        func pulses() -> Int {
            layers(matrix.layer!).filter { $0.animation(forKey:"pulse") != nil }.count
        }
        for visible in [true,false,true,false,true] {
            window.showing = visible
            NotificationCenter.default.post(name:NSWindow.didChangeOcclusionStateNotification,object:window)
            precondition(pulses() == (visible ? 6 : 0))
        }
        matrix.update(agent:.claude, moving:false)
        precondition(pulses() == 0)
        matrix.update(agent:.claude, moving:true)
        window.contentView = nil
        precondition(pulses() == 0)
        precondition(motions().isEmpty)
        print("PASS — hamster reactions, compact and full sizes, motion preferences and occlusion")
    }
}
