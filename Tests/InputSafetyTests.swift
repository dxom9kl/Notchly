import AppKit

@main
struct InputSafetyTests {
    @MainActor static func main() {
        var preview = InputGate(preview:true)
        preview.receive(.trusted(true))
        precondition(!preview.open)
        preview.receive(.request(true))
        precondition(preview.open)
        preview.receive(.settings(true))
        preview.receive(.trusted(false))
        preview.receive(.trusted(true))
        preview.receive(.request(true))
        preview.receive(.settings(false))
        precondition(!preview.open && preview.interrupted)
        preview.receive(.request(true))
        precondition(preview.open)
        // Trust changes may be coalesced by the OS. Assume the only two
        // trusted samples were taken before and after a complete off/on cycle.
        for _ in 0..<500 {
            for event:InputGate.Signal in [.settings(true),.settings(true),.trusted(true),.request(true),
                                          .asleep(true),.settings(false),.asleep(false),.trusted(true)] {
                preview.receive(event)
                precondition(!preview.open && !preview.requested && preview.interrupted)
                precondition(preview.pausesAccessibility == (preview.settings || preview.asleep))
            }
            preview.receive(.request(true))
            precondition(preview.open && !preview.pausesAccessibility)
        }
        for type:CGEventType in [.tapDisabledByTimeout,.tapDisabledByUserInput] {
            precondition(InputPort.ends(type))
            preview.receive(.disabled)
            for _ in 0..<1000 {
                for event:InputGate.Signal in [.trusted(true),.settings(true),.asleep(true),.settings(false),.asleep(false)] {
                    preview.receive(event)
                    precondition(!preview.open)
                }
            }
            preview.receive(.request(true))
            precondition(preview.open)
        }
        for t:CGEventType in [.leftMouseDown,.rightMouseDown,.mouseMoved,.keyDown,.keyUp,.scrollWheel,.flagsChanged] {
            precondition(!InputPort.ends(t))
        }
        let events:[InputGate.Signal] = [.trusted(true),.trusted(false),.settings(true),.settings(false),.disabled,
                                        .request(true),.request(false),.asleep(true),.asleep(false)]
        var cases = 0
        func walk(_ gate:InputGate,_ remaining:Int) {
            if remaining == 0 { return }
            for event in events {
                var next = gate
                next.receive(event)
                if next.open {
                    precondition(next.trusted && !next.asleep && !next.settings && next.requested && !next.interrupted)
                    if gate.interrupted {
                        guard case .request(true) = event else { fatalError("silent reactivation") }
                    }
                }
                switch event {
                case .trusted(false),.disabled,.settings(true),.asleep(true),.request(false):precondition(!next.open)
                default:break
                }
                cases += 1
                walk(next,remaining-1)
            }
        }
        walk(InputGate(preview:true),6)
        walk(InputGate(preview:false),6)
        precondition(cases == 1_195_740)
        let control = InputSafety(preview:true)
        var starts = 0,stops = 0,open = false
        control.onChange = { value in
            if value.open && !open { starts += 1 }
            if !value.open && open { stops += 1 }
            open = value.open
        }
        for event:InputGate.Signal in [.trusted(true),.request(true),.settings(true),.settings(true),.trusted(false),.trusted(true),
                                       .settings(false),.request(true),.disabled,.disabled,.trusted(true)] { control.send(event) }
        precondition(starts == 2 && stops == 2 && !open)
        print("PASS — 500 unobserved revoke/grant cycles, \(cases) gate transitions plus 10,000 notifications after timeout and user disable. No system input or privacy changes.")
    }
}
