import Foundation

@main
struct WidgetTimeTests {
    static func main() {
        let start = Date(timeIntervalSince1970:1_709_208_000)
        var clock = WorkClock(kind:.countdown,duration:121)
        clock.toggle(start)
        precondition(clock.seconds(start+1.25) == 120)
        clock.toggle(start+20)
        precondition(clock.seconds(start+1_000) == 101 && clock.alarm == nil)
        clock.toggle(start+1_200)
        precondition(clock.alarm == start+1_301)
        precondition(!clock.finish(at:start+1_300) && clock.finish(at:start+1_302))
        precondition(!clock.finish(at:start+1_500) && !clock.active)
        var focus = WorkClock(kind:.focus,duration:1500)
        for i in 1...4 {
            focus.toggle(start)
            precondition(focus.finish(at:start+1500) && focus.resting && focus.rounds == i)
            precondition(focus.target == (i == 4 ? 900:300))
            focus.toggle(start)
            precondition(focus.finish(at:start+900) && !focus.resting)
        }
        var sw = WorkClock(kind:.stopwatch,duration:0)
        sw.toggle(start); sw.mark(start+1); sw.mark(start+3)
        precondition(sw.laps == [3,1] && WorkClock.formatted(sw.seconds(start+3601)) == "1:00:01")
        var water = WaterDay(date:start)
        water.drink(3,at:start)
        precondition(water.value(start) == 3 && water.value(start+172800) == 0)
        let leap = WidgetCalendars(start,zone:"UTC",calendar:Calendar(identifier:.gregorian))
        precondition(leap.ordinal(year:true).count == 366 && leap.ordinal(year:false).count == 29)
        precondition(leap.dates(month:false).count == 7 && leap.dates(month:true).count == 42)
        let city = WidgetCalendars(start,zone:"Asia/Tokyo")
        precondition(city.int(.hour) != leap.int(.hour))
        let band = WorkdayBand(local:leap,others:[TimeZone(identifier:"Asia/Kolkata")!])
        precondition(band.cells.count == 24 && band.cells.filter(\.now).count == 1)
        precondition(band.best?.duration == 3*3600)
        precondition(WorkdayBand.difference(TimeZone(identifier:"Asia/Kathmandu")!,from:leap.zone,at:start) == "+5:45")
        let iso = ISO8601DateFormatter()
        var utc = Calendar(identifier:.gregorian)
        utc.timeZone = TimeZone(identifier:"UTC")!
        for hour in 0..<24 {
            for minute in 0..<60 {
                let now = utc.date(from:DateComponents(year:2024,month:12,day:31,hour:hour,minute:minute,second:15))!
                let w = WidgetCalendars(now,zone:"UTC",calendar:utc)
                precondition(w.int(.hour) == hour)
                precondition(w.timestamp(twelve:true).hasSuffix(hour<12 ? " AM":" PM"))
                precondition(w.timestamp(twelve:true).count == 8 && w.timestamp(twelve:false,seconds:true).count == 8)
                precondition(w.ordinal(year:true).today == 366 && w.ordinal(year:true).count == 366)
                let quiet = WaterQuiet(enabled:true)
                let muted = hour >= 22 || hour < 8
                precondition(quiet.muted(at:now,calendar:utc) == muted)
                let next = quiet.delivery(now,calendar:utc)
                precondition(!quiet.muted(at:next,calendar:utc) && next >= now)
                if muted { precondition(utc.component(.hour,from:next) == 8) }
            }
        }
        for (stamp,display) in [("2026-01-01T00:00:00Z","12:00 AM"),("2026-01-01T12:00:00Z","12:00 PM")] {
            let w = WidgetCalendars(iso.date(from:stamp)!,zone:"UTC")
            precondition(w.timestamp(twelve:true) == display && w.hourHand == 0)
            precondition(w.ordinal(year:true).today == 1)
        }
        let hand = WidgetCalendars(iso.date(from:"2026-01-01T08:30:00Z")!,zone:"UTC")
        precondition(abs(hand.hourHand - 8.5/12) < 0.00001)
        for (month,count) in [(1,31),(2,28),(4,30),(12,31)] {
            let now = utc.date(from:DateComponents(year:2025,month:month,day:1))!
            precondition(WidgetCalendars(now,zone:"UTC",calendar:utc).ordinal(year:false).count == count)
        }
        for (stamp,hours) in [("2026-03-08T14:00:00Z",23),("2026-11-01T14:00:00Z",25)] {
            let local = WidgetCalendars(iso.date(from:stamp)!,zone:"America/New_York")
            let states = WorkdayBand(local:local,others:[])
            precondition(states.cells.count == hours && states.cells.filter(\.now).count == 1)
            precondition(states.best?.duration == 9*3600)
        }
        precondition(UnitFamily.height.convert("180",from:0,to:1) == "5′ 11″")
        precondition(UnitFamily.height.convert("6′ 0″",from:1,to:0) == 182.88.formatted(.number.precision(.significantDigits(1...9))))
        precondition(UnitFamily.temperature.convert("32",from:1,to:0) == "0")
        precondition(UnitFamily.height.convert("6′12″",from:1,to:0) == nil)
        precondition(UnitFamily.height.convert("-2",from:0,to:1) == nil)
        precondition(UnitFamily.speed.convert("3,6",from:0,to:2) == "1")
        precondition(UnitFamily.length.convert("1,5",from:0,to:2) == "150")
        // The converter understands what it has written itself.
        let long = UnitFamily.length.convert("1234.5",from:4,to:0)!
        precondition(UnitFamily.length.convert(long,from:0,to:4) == 1234.5.formatted(.number.precision(.significantDigits(1...9))),long)
        precondition(UnitFamily.temperature.convert("0",from:0,to:1) == "32")
        precondition(UnitFamily.data.convert("nan",from:0,to:1) == nil)
        precondition(UnitFamily.mass.convert("",from:0,to:1) == nil)
        print("Timer, focus intervals, laps, hydration, zones, leap year and units passed")
    }
}
