import AppKit

@main
struct CommandTabTests {
    static func main() {
        let switches:[CGEventFlags] = [.maskCommand,.maskAlternate,.maskControl,.maskSecondaryFn,.maskShift,.maskAlphaShift]
        for bits in 0..<64 {
            var flags = CGEventFlags()
            for index in switches.indices where bits & (1 << index) != 0 { flags.insert(switches[index]) }
            for context in 0..<8 {
                let result = CommandTab.direction(tab:context&1 == 1,flags:flags,secure:context&2 != 0,active:context&4 != 0)
                if bits & 15 == 1 && context == 5 { precondition(result == (bits & 16 == 0 ? 1:-1)) }
                else { precondition(result == nil) }
            }
        }
        print("512 synthetic Command-Tab combinations passed without registering an event tap or sending keys")
    }
}
