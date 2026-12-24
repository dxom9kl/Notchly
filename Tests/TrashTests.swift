import Foundation

@main struct TrashTests {
    actor Fixture {
        var calls = 0
        func measure() async -> TrashWatch.Status {
            calls += 1
            switch calls {
            case 1: return .unavailable
            case 2: return .full
            default:
                try? await Task.sleep(for:.milliseconds(36))
                return .empty
            }
        }
    }
    @MainActor static func main() async throws {
        precondition(TrashWatch.parse(Data("true\n".utf8),success:true) == .full)
        precondition(TrashWatch.parse(Data("false\n".utf8),success:true) == .empty)
        precondition(TrashWatch.parse(Data("true".utf8),success:false) == .unavailable)
        for junk in ["","0","unknown","foo\ntrue"] {
            precondition(TrashWatch.parse(Data(junk.utf8),success:true) == .unavailable)
        }
        let fixture = Fixture()
        var seen:[TrashWatch.Status] = []
        let watch = TrashWatch(read:{ await fixture.measure() },changed:{ seen.append($0) })
        watch.check(retry:true)
        precondition(seen.isEmpty && !watch.enabled)
        watch.use(true)
        for _ in 0..<100 where seen.isEmpty { try await Task.sleep(for:.milliseconds(5)) }
        precondition(seen == [.unavailable])
        for _ in 0..<2000 { watch.check() }
        watch.check(retry:true)
        for _ in 0..<100 where seen.count == 1 { try await Task.sleep(for:.milliseconds(5)) }
        precondition(seen == [.unavailable,.full])
        watch.check(retry:true)
        try await Task.sleep(for:.milliseconds(4))
        watch.record(full:true)
        watch.use(false)
        try await Task.sleep(for:.milliseconds(50))
        let calls = await fixture.calls
        precondition(seen == [.unavailable,.full,.full] && calls <= 3)
        watch.use(true)
        watch.use(false)
        try await Task.sleep(for:.milliseconds(45))
        precondition(seen.count == 3)
        print("Trash status, cancelled stale read, permission denial and retry passed. Fake Finder only.")
    }
}
