import Foundation

protocol LevelRoute:AnyObject {
    var plan:MixerPlan { get }
    var level:Int { get }
    func set(_ percent:Int)
    func running() -> Bool
    func stop()
}
extension MixerRoute:LevelRoute {}

struct MixerSnapshot:Equatable,Sendable {
    var choices = [String:MixerPlan]()
    var levels = [String:Int]()
    var error:MixerError?
    var serial = 0
}

/// The HAL and device startup may block on a permission prompt. Serialize
/// teardown, gain changes and rescans outside both the UI and IO threads.
actor MixerEngine {
    typealias Inventory = @Sendable () -> [String:MixerPlan]?
    typealias Open = @Sendable (MixerPlan,Int) throws -> LevelRoute
    private let list:Inventory
    private let connect:Open
    private var routes:[String:LevelRoute] = [:]
    private var state = MixerSnapshot()

    init(list:@escaping Inventory = { MixerHardware.paths() },connect:@escaping Open = { plan,level in
        guard #available(macOS 14.2,*) else { throw MixerError.unavailable }
        let next = MixerRoute(plan:plan,level:level)
        try next.start()
        return next
    }) {
        self.list = list
        self.connect = connect
    }

    @discardableResult
    func scan() -> MixerSnapshot {
        guard let known = list() else {
            reset()
            state.error = .unsupported
            return state
        }
        if state.error == .unsupported { state.error = nil }
        state.choices = known
        for (name,route) in routes {
            let retained = route.plan.continues(on:known[name])
            guard retained,route.running() else {
                route.stop()
                routes[name] = nil
                if retained { state.error = .failed }
                else if known[name] != nil { state.error = .changed }
                continue
            }
        }
        return result()
    }

    func adjust(_ name:String,percent:Int,approved:MixerPlan? = nil) -> MixerSnapshot {
        if percent >= 100 {
            routes.removeValue(forKey:name)?.stop()
            state.error = nil
        } else if let route = routes[name] {
            route.set(max(0,percent))
        } else if let approved {
            guard approved.valid,approved.processes.allSatisfy({ $0.client == name }),
                  approved.continues(on:list()?[name]) else { state.error = .changed; return result() }
            do {
                routes[name] = try connect(approved,max(0,percent))
                state.error = nil
            } catch { state.error = error as? MixerError ?? .failed }
        }
        return result()
    }
    @discardableResult
    func reset() -> MixerSnapshot {
        for route in routes.values { route.stop() }
        routes.removeAll()
        state.choices = [:]
        state.error = nil
        return result()
    }
    private func result() -> MixerSnapshot {
        state.serial &+= 1
        state.levels = routes.mapValues(\.level)
        return state
    }
    deinit { for route in routes.values { route.stop() } }
}
