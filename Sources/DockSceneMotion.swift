import Foundation

/// Scene time stops while a panel is offscreen or its animation is idle.
/// Use uptime for movement and local civil time for the sky. Waking the Mac,
/// crossing a DST boundary or adjusting the clock must never teleport a train.
struct DockSceneMotion {
    private var elapsed: TimeInterval = 0
    private var start: TimeInterval?
    mutating func run(_ active: Bool, at time: TimeInterval) {
        guard time.isFinite, active != (start != nil) else { return }
        elapsed = seconds(at:time)
        start = active ? time : nil
    }
    func seconds(at time: TimeInterval) -> TimeInterval {
        guard let start, time.isFinite else { return elapsed }
        return elapsed + max(0,time - start)
    }
    static func snow(since clear: TimeInterval, at time: TimeInterval) -> Double {
        guard clear > 0, time >= clear else { return 1 }
        return min(1, (time-clear)/60)
    }
    static func trainFront(width:Double, length:Double, seconds:Double) -> Double {
        let period = max(1,width+length)
        let origin = max(0,min(width-8,width*0.57+length*0.5))
        return (origin+max(0,seconds)*35).truncatingRemainder(dividingBy:period)
    }
}

/// These hues are decorative local-time bands. No location lookup is needed.
struct DockTwilight: Equatable {
    var day:Double
    var night:Double
    static let evening = Self(day:0,night:0)
    static func sky(at date:Date, calendar:Calendar = .autoupdatingCurrent) -> Self {
        let parts = calendar.dateComponents([.hour,.minute],from:date)
        let hour = Double(parts.hour ?? 18)+Double(parts.minute ?? 0)/60
        func blend(_ from:Double,_ to:Double) -> Double {
            let u = max(0,min(1,(hour-from)/(to-from)))
            return u*u*(3-2*u)
        }
        return Self(day:blend(6,9)*(1-blend(16,18)),night:1-blend(4,6)+blend(19,22))
    }
}

/// Remember badge values by app identity, never by the index of a carriage.
/// Opening a theme or reordering the Dock is not a new notification.
struct DockCargoBadges {
    private var previous:[String:String]?
    mutating func update(_ values:[String:String]) -> Set<String> {
        defer { previous = values }
        guard let previous else { return [] }
        return Set(values.compactMap { key, value in
            guard let old = previous[key], !value.isEmpty, value != old else { return nil }
            if let oldCount = Int(old), let newCount = Int(value), newCount <= oldCount { return nil }
            return key
        })
    }
}
