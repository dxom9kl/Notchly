import Foundation

/// Steps of the volume and its keys. The volume of this Mac stays as it is.
@main
struct VolumeTests {
    static func main() {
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

        // Sound up, sound down and mute, pressed and released. Brightness and playback belong to macOS.
        func read(_ key: Int, _ state: Int) -> (key: VolumeKey, pressed: Bool)? { VolumeKey.read(key << 16 | state << 8) }
        precondition(read(0, 0x0A)! == (.up, true) && read(1, 0x0A)! == (.down, true) && read(7, 0x0B)! == (.mute, false))
        precondition(VolumeKey.read(0 << 16 | 0x0A << 8 | 1)! == (.up, true))
        precondition([2, 3, 16, 17, 18].allSatisfy { read($0, 0x0A) == nil })
        print("PASS — steps of the volume, its picture and the keys")
    }
}
