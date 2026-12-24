import AppKit

/// Steps of the volume and its keys. The volume of this Mac stays as it is.
@main
struct VolumeTests {
    @MainActor static func main() {
        func steps(_ start: Double, up: Bool, fine: Bool = false, _ count: Int) -> [Double] {
            var level = VolumeLevel(share: start)
            return (0..<count).map { _ in level = level.stepped(up: up, fine: fine); return level.share }
        }
        precondition(steps(0.25, up: true, 2) == [0.3125, 0.375] && steps(0.25, up: false, 2) == [0.1875, 0.125])
        // From a place between two marks the first step goes to the next mark.
        precondition(steps(0.27, up: true, 1) == [0.3125] && steps(0.27, up: false, 1) == [0.25])
        // Devices round a little. That must not swallow a step.
        precondition(steps(0.24999, up: true, 1) == [0.3125] && steps(0.25001, up: false, 1) == [0.1875])
        precondition(steps(0.5, up: true, fine: true, 1) == [0.515625])
        precondition(steps(0.97, up: true, 3) == [1, 1, 1] && steps(0.03, up: false, 3) == [0, 0, 0])
        precondition(VolumeLevel(share: 0.4, muted: true).stepped(up: true, fine: false) == VolumeLevel(share: 0.4375))

        precondition(VolumeLevel(share: 0.254).percent == 25 && VolumeLevel(share: 0.9, muted: true).percent == 0)
        precondition([0, 0.2, 0.5, 1].map { VolumeLevel(share: $0).symbol } == ["speaker.slash.fill", "speaker.wave.1.fill", "speaker.wave.2.fill", "speaker.wave.3.fill"])

        // Sound up, sound down and mute, pressed and released. Other keys are routed separately.
        func read(_ key: Int, _ state: Int) -> (key: VolumeKey, pressed: Bool)? { VolumeKey.read(key << 16 | state << 8) }
        precondition(read(0, 0x0A)! == (.up, true) && read(1, 0x0A)! == (.down, true) && read(7, 0x0B)! == (.mute, false))
        precondition(VolumeKey.read(0 << 16 | 0x0A << 8 | 1)! == (.up, true))
        precondition([2, 3, 16, 17, 18].allSatisfy { read($0, 0x0A) == nil })
        routing()
        lights()
        print("PASS — volume steps, media key routing, independent light controls and reconnect")
    }

    @MainActor static func routing() {
        let volume = Volume()
        var shown = 0, observed:[Int] = []
        volume.announce = { _ in shown += 1 }
        volume.observed = { observed.append($0?.percent ?? -1) }
        for l in [0.5,0.5,0.7,.nan,1.3,1] { volume.sync(.init(share:l)) }
        volume.sync(.init(share:1,muted:true))
        precondition(shown == 0 && observed == [50,70,100,0])
        let all = VolumeKeys.Wanted(steps: true, mute: true, display: true, keyboard: true, transport: true)
        func key(_ code: Int, _ flags: CGEventFlags = [], on: VolumeKeys.Wanted? = nil,
                 phase: Int = 10, repeating: Bool = false) -> VolumeKeys.Press? {
            VolumeKeys.route(code << 16 | phase << 8 | (repeating ? 1 : 0), flags: flags, wanted: on ?? all)
        }
        for code in [0, 1, 2, 3, 7, 16, 17, 18, 19, 20, 21, 22, 23] {
            precondition(key(code, on: .init()) == nil && key(code, phase: 9) == nil)
            precondition(key(code, .maskAlternate) == nil && key(code, .maskCommand) == nil && key(code, .maskControl) == nil)
        }
        precondition(key(0)?.action == .sound(.up) && key(7, on: .init(steps: true)) == nil)
        for code in [2, 3, 21, 22, 23] {
            let press = key(code, [.maskShift, .maskAlternate], repeating: true)!
            precondition(press.pressed && press.fine && press.consumes && press.action == .light(LightKey(code: code)!))
            precondition(key(code, phase: 11)?.pressed == false && key(code, phase: 11)?.consumes == true)
        }
        precondition(key(2, on: .init(keyboard: true)) == nil && key(21, on: .init(display: true)) == nil)
        for (code, command) in [(16, MediaCommand.playPause), (17, .next), (18, .previous), (19, .next), (20, .previous)] {
            precondition(key(code)?.action == .transport(command) && key(code)?.consumes == false)
            precondition(key(code, phase: 11) == nil && key(code, repeating: true) == nil)
        }
        for code in [0,1,2,3,7,21,22,23] {
            let press = key(code)!, repeatPress = key(code,repeating:true)!, up = key(code,phase:11)!
            precondition(press.delivers && up.delivers && repeatPress.consumes)
            precondition(repeatPress.delivers == ![7,23].contains(code))
            precondition(!VolumeKeys.Wanted().accepts(press.action))
            precondition(all.accepts(press.action))
        }
        precondition(key(65) == nil)
    }

    @MainActor static func lights() {
        var available = true, subscriptions = 0, writes = 0, events: [Int] = []
        var room: [() -> Void] = []
        let controller = Brightness { source in
            var level: Float = 0.5
            room.append { level = 0.2 }
            return .init(read: { level }, set: { value in
                guard available else { return false }
                writes += 1
                level = value
                return true
            }, listen: { _ in subscriptions += 1; return { subscriptions -= 1 } })
        }
        controller.changed = { _, value in events.append(value) }
        controller.configure(display: true, keyboard: true)
        let up = LightKey(code: 2)!, down = LightKey(code: 3)!, toggle = LightKey(code: 23)!
        precondition(controller.displayKeys && controller.keyboardKeys && subscriptions == 2 && writes == 0)
        precondition(up.target(from: 1, previous: 1, fine: false) == 1 && down.target(from: 0, previous: 0, fine: false) == 0)
        controller.press(up, fine: false)
        controller.press(down, fine: true)
        controller.press(toggle, fine: false)
        controller.press(toggle, fine: false)
        precondition(events == [56, 55, 0, 50] && writes == 4)
        room.forEach { $0() }
        RunLoop.main.run(until: Date() + 0.05)
        precondition(events.count == 4)
        available = false
        controller.press(up, fine: false)
        precondition(!controller.displayKeys && controller.keyboardKeys && events.count == 4)
        available = true
        controller.reconnect()
        precondition(controller.displayKeys && subscriptions == 2 && writes == 4)
        controller.configure(display: false, keyboard: false)
        controller.press(down, fine: false)
        precondition(subscriptions == 0 && writes == 4 && !controller.keyboardKeys)
        let none = Brightness { _ in nil }
        none.configure(display: true, keyboard: true)
        precondition(!none.displayKeys && !none.keyboardKeys)
    }
}
