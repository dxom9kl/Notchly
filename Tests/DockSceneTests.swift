import Foundation

@main
struct DockSceneTests {
    static func main() {
        var phase = DockSceneMotion()
        precondition(phase.seconds(at:42) == 0)
        phase.run(true,at:100)
        phase.run(true,at:101)
        phase.run(false,at:102)
        precondition(phase.seconds(at:12000) == 2)
        phase.run(true,at:12100)
        precondition(phase.seconds(at:12100) == 2 && phase.seconds(at:12101) == 3)
        phase.run(false,at:12103)
        precondition(phase.seconds(at:.infinity) == 5)
        precondition(DockSceneMotion.snow(since:0,at:101) == 1)
        precondition(DockSceneMotion.snow(since:101,at:101) == 0)
        precondition(DockSceneMotion.snow(since:101,at:131) == 0.5)
        precondition(DockSceneMotion.snow(since:101,at:36000) == 1)
        precondition(DockSceneMotion.snow(since:101,at:90) == 1)
        for width in [30.0,139,284,380,1250] {
            for length in [100.0,139,373] {
                var x = DockSceneMotion.trainFront(width:width,length:length,seconds:0)
                for i in 1...2400 {
                    let next = DockSceneMotion.trainFront(width:width,length:length,seconds:Double(i)/24)
                    precondition(next >= 0 && next <= width+length)
                    let travel = next-x+(next < x ? length+width:0)
                    precondition(abs(travel-35.0/24) < 0.0001)
                    x = next
                }
            }
        }
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT:0)!
        let day = Date(timeIntervalSince1970:0)
        let values = (0...1440).map { DockTwilight.sky(at:day.addingTimeInterval(Double($0)*60),calendar:calendar) }
        precondition(values.first == values.last && values[0].night == 1 && values[12*60].day == 1 && values[18*60] == .evening)
        for (a,b) in zip(values,values.dropFirst()) {
            precondition(a.day+a.night <= 1 && a.day >= 0 && a.night >= 0)
            precondition(abs(a.day-b.day)+abs(a.night-b.night) < 0.02)
        }
        calendar.timeZone = TimeZone(identifier:"America/Los_Angeles")!
        precondition(DockTwilight.sky(at:day.addingTimeInterval(12*3600),calendar:calendar).night == 1)
        var badge = DockCargoBadges()
        precondition(badge.update(["a":"1","b":""]).isEmpty)
        precondition(badge.update(["b":"","a":"1"]).isEmpty)
        precondition(badge.update(["b":"•","a":"2"]) == ["b","a"])
        precondition(badge.update(["a":"2","b":"•"]).isEmpty)
        precondition(badge.update(["a":"1"]).isEmpty)
        precondition(badge.update(["c":"9","b":"•"]).isEmpty)
        precondition(badge.update(["b":"","c":"10"]) == ["c"])
        print("PASS — 36,000 train frames, local sky and time-zone changes, snow cap, pause, per-app badge edges")
    }
}
