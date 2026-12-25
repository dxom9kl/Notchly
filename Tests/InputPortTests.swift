import AppKit

// This test executable only compiles InputSafety.swift and this file. These
// two module-local types replace the Core Graphics event and factory at
// compile time. No system tap, synthetic system input, or AX access is used.
// The port, run loop, shutdown path, and filter are the production code.
typealias CGEventTapCallBack = (UnsafeRawPointer?,CGEventType,CGEvent,UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>?

final class CGEvent {
    final class Fixture: @unchecked Sendable {
        let callback:CGEventTapCallBack
        let context:UnsafeMutableRawPointer?
        let mach:CFMachPort
        init(callback:@escaping CGEventTapCallBack,context:UnsafeMutableRawPointer?) {
            self.callback = callback
            self.context = context
            mach = CFMachPortCreate(nil,{ _,_,_,_ in },nil,nil)
        }
        func forwards(_ type:CGEventType) -> Bool {
            let event = CGEvent()
            return withExtendedLifetime(event) {
                callback(nil,type,event,context)?.takeUnretainedValue() === event
            }
        }
    }
    static var captured:Fixture?
    static var available = true
    static func tapCreate(tap:CGEventTapLocation,place:CGEventTapPlacement,options:CGEventTapOptions,
                          eventsOfInterest:CGEventMask,callback:@escaping CGEventTapCallBack,
                          userInfo:UnsafeMutableRawPointer?) -> CFMachPort? {
        precondition(tap == .cgSessionEventTap && place == .headInsertEventTap && options == .defaultTap)
        guard available else { return nil }
        precondition(captured == nil)
        let value = Fixture(callback:callback,context:userInfo)
        captured = value
        return value.mach
    }
    static func take() -> Fixture {
        defer { captured = nil }
        return captured!
    }
}

@main struct InputPortTests {
    static func awaitClose(_ fixture:CGEvent.Fixture) async {
        let end = ContinuousClock.now + .seconds(5)
        while CFMachPortIsValid(fixture.mach) {
            precondition(ContinuousClock.now < end,"Port worker failed to release its private source")
            try? await Task.sleep(for:.milliseconds(2))
        }
    }
    @MainActor static func main() async {
        var notices = 0
        func make(_ filter:@escaping InputPort.Filter) -> InputPort? {
            InputPort(name:"Notchly private run-loop fixture",mask:0,disabled:{ notices += 1 },filter:filter)
        }
        CGEvent.available = false
        precondition(make { _,_ in fatalError() } == nil)
        CGEvent.available = true

        // Stop before, during and after the worker starts. Duplicate stop and
        // teardown notifications must never reopen it or fire a second notice.
        for i in 0..<64 {
            let port = make { type,_ in type == .keyDown }!
            let fake = CGEvent.take()
            let signal:CGEventType = i.isMultiple(of:2) ? .tapDisabledByTimeout:.tapDisabledByUserInput
            if i.isMultiple(of:3) { try? await Task.sleep(for:.milliseconds(2)) }
            let interrupted = !i.isMultiple(of:4)
            withExtendedLifetime(port) {
                precondition(fake.forwards(.leftMouseDown) && fake.forwards(.keyUp))
                precondition(!fake.forwards(.keyDown))
                if interrupted { _ = fake.forwards(signal) } else { port.stop() }
                precondition(!port.accepting)
                _ = fake.forwards(signal)
                for type:CGEventType in [.keyDown,.keyUp,.leftMouseDown,.rightMouseDown,.scrollWheel] {
                    precondition(fake.forwards(type))
                }
                port.stop()
            }
            await awaitClose(fake)
        }
        // The system may invalidate the source without a disabled event.
        // The worker must leave its run loop and tell its owner on its own.
        let detached = make { _,_ in fatalError() }!
        let invalid = CGEvent.take()
        try? await Task.sleep(for:.milliseconds(8))
        CFMachPortInvalidate(invalid.mach)
        let limit = ContinuousClock.now + .seconds(3)
        while detached.accepting && ContinuousClock.now < limit {
            try? await Task.sleep(for:.milliseconds(2))
        }
        precondition(!detached.accepting,"Invalidation failed to disarm the filter")
        detached.stop()
        // Revoke in between the two acceptance checks. A key already being
        // considered for handling must be given back unchanged.
        let inside = DispatchSemaphore(value:0),resume = DispatchSemaphore(value:0)
        let port = make { _,_ in
            inside.signal()
            precondition(resume.wait(timeout:.now()+5) == .success)
            return true
        }!
        let fake = CGEvent.take()
        let pending = Task.detached { [port] in
            withExtendedLifetime(port) { fake.forwards(.keyDown) }
        }
        precondition(inside.wait(timeout:.now()+5) == .success)
        port.stop(interrupted:true)
        resume.signal()
        let forwarded = await pending.value
        precondition(forwarded && !port.accepting)
        await awaitClose(fake)
        await withCheckedContinuation { (continuation:CheckedContinuation<Void,Never>) in
            DispatchQueue.main.async { continuation.resume() }
        }
        precondition(notices == 50)
        print("PASS — 66 private port shutdowns, invalidation, duplicate disable signals and in-flight handback. No macOS event tap.")
    }
}
