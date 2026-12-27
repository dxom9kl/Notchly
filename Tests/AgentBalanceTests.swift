import Foundation

@main
struct AgentBalanceTests {
    private final class Mock {
        var saved = false
        var lookups = 0
        var writable = true
        var failing:AgentService.Failure?
        var amount = 42.0
        var calls = 0
        var local = 0
        var date = Date(timeIntervalSince1970:1000)
        var waiting:CheckedContinuation<Void,Never>?
        func sources() -> Agents.Sources {
            .init(local:{ [self] in local += 1;return ([.codex],[:],false) },
                  has:{ [self] agent in
                      precondition(!Thread.isMainThread)
                      lookups += 1
                      return agent == .deepseek && saved
                  },
                  key:{ [self] _ in saved ? "fixture-current":nil },
                  save:{ [self] key,_ in
                      if !writable { return false }
                      saved = key != nil
                      return true
                  },
                  ask:{ [self] agent,key in
                      precondition(agent == .deepseek)
                      calls += 1
                      if let failing { throw failing }
                      let stamp = date, left = amount
                      if key == "fixture-wait" {
                          await withCheckedContinuation { waiting = $0 }
                      }
                      return .init(money:.init(left:left,currency:"USD"),seen:stamp)
                  },link:{ _ in preconditionFailure() })
        }
    }
    @MainActor static func waitFor(_ test:()->Bool) async {
        for _ in 0..<500 {
            if test() { return }
            try? await Task.sleep(for:.milliseconds(5))
        }
        preconditionFailure("balance fixture timed out")
    }
    @MainActor static func main() async {
        var offers = UpdateOffers()
        precondition(!offers.shouldNotify(build:"22",manual:true,preview:false))
        precondition(!offers.shouldNotify(build:"22",manual:false,preview:true))
        precondition(!offers.shouldNotify(build:" ",manual:false,preview:false))
        precondition(offers.shouldNotify(build:"22",manual:false,preview:false))
        for _ in 0..<512 { precondition(!offers.shouldNotify(build:" 22 ",manual:false,preview:false)) }
        precondition(offers.shouldNotify(build:"23",manual:false,preview:false))
        precondition(!offers.shouldNotify(build:"22",manual:false,preview:false))
        precondition(AgentKeys.service(preview:false) == "Notchly")
        precondition(AgentKeys.service(preview:true) != AgentKeys.service(preview:false))
        let mock = Mock(), id = Agent.deepseek
        let agents = Agents(sources:mock.sources())
        agents.options.cards = false
        precondition(!agents.setKey("fixture-ignore",for:.codex))
        precondition(!agents.setKey("no",for:id))
        mock.saved = true
        agents.inDock = true
        await waitFor { agents.found.contains(id) }
        precondition(mock.calls == 0 && mock.local > 0)
        let initial = mock.local
        agents.restart()
        await waitFor { mock.local > initial }
        precondition(mock.lookups == Agent.allCases.filter(\.needsKey).count)
        agents.inDock = false
        precondition(agents.setKey("fixture-wait",for:id))
        await waitFor { mock.waiting != nil }
        agents.requestBalance(id)
        precondition(mock.calls == 1)
        mock.amount = 8.5
        precondition(agents.setKey("fixture-current",for:id))
        await waitFor { agents.asking.isEmpty }
        precondition(agents.usage[id]?.money?.left == 8.5)
        mock.waiting?.resume();mock.waiting = nil
        await Task.yield()
        precondition(agents.usage[id]?.money?.left == 8.5)
        mock.failing = .offline
        agents.requestBalance(id)
        await waitFor { agents.asking.isEmpty }
        precondition(agents.failures[id] == .offline && agents.balanceWarning(id) != nil)
        precondition(agents.usage[id]?.money?.left == 8.5)
        mock.failing = nil;mock.amount = 30;mock.date = .init(timeIntervalSince1970:50)
        agents.requestBalance(id)
        await waitFor { agents.asking.isEmpty }
        precondition(agents.usage[id]?.money?.left == 8.5)
        mock.date = .init(timeIntervalSince1970:1050);mock.amount = -4.5
        agents.requestBalance(id)
        await waitFor { agents.asking.isEmpty }
        precondition(agents.usage[id]?.money?.left == -4.5 && agents.balanceWarning(id) == nil)
        mock.writable = false
        precondition(!agents.setKey(nil,for:id))
        precondition(mock.saved && agents.usage[id] != nil && agents.storageFailures.contains(id))
        mock.writable = true;mock.failing = .key
        agents.requestBalance(id)
        await waitFor { agents.asking.isEmpty }
        precondition(agents.usage[id] == nil && agents.failures[id] == .key)
        mock.failing = nil
        precondition(agents.setKey("fixture-wait",for:id))
        await waitFor { mock.waiting != nil }
        precondition(agents.setKey(nil,for:id))
        mock.waiting?.resume();mock.waiting = nil
        await Task.yield()
        precondition(agents.usage[id] == nil && !agents.found.contains(id) && agents.asking.isEmpty)
        // Successful edits invalidate presence immediately, even inside its TTL.
        mock.saved = true
        agents.inDock = true
        await waitFor { agents.found.contains(id) }
        precondition(mock.lookups == 2 * Agent.allCases.filter(\.needsKey).count)
        agents.inDock = false
        print("PASS — scheduled update deduplication, no keyed Dock polling, late and offline balances, removal in flight, storage failures")
    }
}
