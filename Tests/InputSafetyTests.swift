import AppKit

@main
struct InputSafetyTests {
    @MainActor static func main() {
        var session = InputGate()
        session.receive(.trusted(true))
        precondition(!session.open)
        session.receive(.request(true))
        precondition(session.open)
        session.receive(.settings(true))
        session.receive(.trusted(false))
        session.receive(.trusted(true))
        session.receive(.request(true))
        session.receive(.settings(false))
        precondition(!session.open && session.interrupted)
        session.receive(.request(true))
        precondition(session.open)
        // Trust changes may be coalesced by the OS. Assume the only two
        // trusted samples were taken before and after a complete off/on cycle.
        for _ in 0..<500 {
            for event:InputGate.Signal in [.settings(true),.settings(true),.trusted(true),.request(true),
                                          .asleep(true),.settings(false),.asleep(false),.trusted(true)] {
                session.receive(event)
                precondition(!session.open && !session.requested && session.interrupted)
                precondition(session.pausesAccessibility == (session.settings || session.asleep))
            }
            session.receive(.request(true))
            precondition(session.open && !session.pausesAccessibility)
        }
        for type:CGEventType in [.tapDisabledByTimeout,.tapDisabledByUserInput] {
            precondition(InputPort.ends(type))
            session.receive(.disabled)
            for _ in 0..<1000 {
                for event:InputGate.Signal in [.trusted(true),.settings(true),.asleep(true),.settings(false),.asleep(false)] {
                    session.receive(event)
                    precondition(!session.open)
                }
            }
            session.receive(.request(true))
            precondition(session.open)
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
        // Test a clean start and an active, explicitly opted-in session.
        let startup = InputGate()
        precondition(!startup.open && !startup.requested && !startup.trusted)
        walk(startup,6)
        precondition(session.open)
        walk(session,6)
        precondition(cases == 1_195_740)
        let control = InputSafety()
        var starts = 0,stops = 0,open = false
        control.onChange = { value in
            if value.open && !open { starts += 1 }
            if !value.open && open { stops += 1 }
            open = value.open
        }
        for event:InputGate.Signal in [.trusted(true),.request(true),.settings(true),.settings(true),.trusted(false),.trusted(true),
                                       .settings(false),.request(true),.disabled,.disabled,.trusted(true)] { control.send(event) }
        precondition(starts == 2 && stops == 2 && !open)
        // Who wants the keys all the time gets them back after System Settings, but never after macOS has closed the port.
        let always = InputSafety()
        always.keeps = true
        always.resume()
        precondition(!always.gate.open,"Nothing without the permission")
        for event:InputGate.Signal in [.trusted(true),.request(true),.settings(true)] { always.send(event) }
        always.resume()
        precondition(!always.gate.open,"Nor while System Settings is open")
        always.send(.settings(false))
        precondition(!always.gate.open && always.gate.interrupted)
        always.resume()
        precondition(always.gate.open)
        always.send(.disabled);always.resume()
        precondition(!always.gate.open,"Only a person opens it after that")
        // The next start may take the keys only if somebody wants that and the last one gave them back.
        let name = "NotchlyTests.InputSafety", store = UserDefaults(suiteName:name)!
        store.removePersistentDomain(forName:name)
        defer { store.removePersistentDomain(forName:name) }
        let memory = InputMemory(defaults:store)
        precondition(!memory.begin(),"A first start leaves the keys with macOS")
        memory.note(true); memory.note(false)
        precondition(!memory.begin(),"Using them once is no wish for the next time")
        memory.keeps = true
        memory.note(true); memory.note(false)
        precondition(memory.begin() && memory.keeps)
        memory.note(true)
        precondition(!memory.begin() && !memory.keeps,"After a crash they stay with macOS")
        precondition(!memory.begin(),"And until somebody wants them again")
        print("PASS — 500 unobserved revoke/grant cycles, \(cases) gate transitions plus 10,000 notifications after timeout and user disable. No system input or privacy changes.")
    }
}
