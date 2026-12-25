import Foundation

/// Wall clock anchors survive sleep. No per-second writes are needed.
struct WorkClock: Equatable, Codable {
    enum Kind: String,Codable { case focus, countdown, stopwatch, water }
    var kind: Kind
    var duration: TimeInterval
    var accumulated: TimeInterval = 0
    var started: Date?
    var rounds = 0
    var resting = false
    var laps: [Double] = []
    var active: Bool { started != nil }
    var target: TimeInterval {
        kind == .stopwatch ? 0 : kind == .focus && resting ? (rounds.isMultiple(of:4) ? 900:300) : duration
    }
    func elapsed(_ date:Date) -> TimeInterval {
        max(0,accumulated + (started.map { max(0,date.timeIntervalSince($0)) } ?? 0))
    }
    func progress(_ date:Date) -> Double {
        let value = elapsed(date)
        return target == 0 ? value.truncatingRemainder(dividingBy:60)/60:min(1,value/max(1,target))
    }
    func seconds(_ date:Date) -> Int {
        let n = target == 0 ? floor(elapsed(date)):ceil(max(0,target-elapsed(date)))
        return Int(min(35999999,n))
    }
    static func formatted(_ seconds:Int) -> String {
        let h = seconds / 3600, m = seconds/60%60, s = seconds%60
        return h > 0 ? String(format:"%d:%02d:%02d",h,m,s):String(format:"%02d:%02d",m,s)
    }
    var alarm: Date? { target > 0 ? started?.addingTimeInterval(target-accumulated):nil }
    mutating func toggle(_ now:Date) {
        if active { accumulated = elapsed(now); started = nil }
        else {
            if target > 0 && accumulated >= target { accumulated = 0 }
            started = now
        }
    }
    mutating func mark(_ date:Date) {
        guard kind == .stopwatch else { return }
        laps.insert(elapsed(date),at:0); laps = Array(laps.prefix(50))
    }
    mutating func reset() {
        accumulated = 0; started = nil; laps = []; rounds = 0; resting = false
    }
    @discardableResult
    mutating func finish(at date: Date) -> Bool {
        guard let alarm, date >= alarm else { return false }
        switch kind {
        case .focus:
            if !resting { rounds += 1 }
            resting.toggle()
            started = nil; accumulated = 0
        case .water: accumulated = 0; started = date
        case .countdown: accumulated = target; started = nil
        case .stopwatch: return false
        }
        return true
    }
}

struct WaterQuiet: Equatable,Codable {
    var enabled = false
    var from = 22
    var until = 8
    func muted(at date:Date,calendar: Calendar = .current) -> Bool {
        guard enabled,(0..<24).contains(from),(0..<24).contains(until),from != until else { return false }
        let hour = calendar.component(.hour,from:date)
        return from > until ? hour >= from || hour < until : hour >= from && hour < until
    }
    func delivery(_ date:Date,calendar:Calendar = .current) -> Date {
        guard muted(at:date,calendar:calendar) else { return date }
        return calendar.nextDate(after:date,matching:DateComponents(hour:until,minute:0,second:0),matchingPolicy:.nextTime) ?? date
    }
}

struct WaterDay: Equatable,Codable {
    var date: Date
    var glasses = 0
    var goal = 8
    func value(_ now:Date) -> Int { Calendar.current.isDate(date,inSameDayAs:now) ? glasses:0 }
    mutating func drink(_ amount:Int,at now:Date) {
        glasses = min(99,max(0,value(now)+amount))
        date = now
    }
}

struct WidgetCalendars {
    var date:Date
    var zone: TimeZone
    var calendar: Calendar
    init(_ date:Date,zone: String? = nil,calendar: Calendar = .current) {
        self.date = date
        self.zone = zone.flatMap(TimeZone.init(identifier:)) ?? .autoupdatingCurrent
        self.calendar = calendar
        self.calendar.timeZone = self.zone
    }
    func int(_ component: Calendar.Component) -> Int { calendar.component(component,from:date) }
    var hourHand: Double { (Double(int(.hour)%12)+Double(int(.minute))/60)/12 }
    func timestamp(twelve: Bool, seconds: Bool = false) -> String {
        let h = int(.hour)
        let shown = twelve ? (h+11)%12+1:h
        let prefix = String(format:"%02d:%02d",shown,int(.minute))
        return prefix + (seconds ? String(format:":%02d",int(.second)):"") + (twelve ? (h < 12 ? " AM":" PM"):"")
    }
    var dayShare: Double {
        guard let d = calendar.dateInterval(of:.day,for:date) else { return 0 }
        return date.timeIntervalSince(d.start)/max(1,d.duration)
    }
    func ordinal(year:Bool) -> (count:Int,today:Int) {
        let unit: Calendar.Component = year ? .year:.month
        let total = calendar.range(of:.day,in:unit,for:date)?.count ?? 0
        let n = calendar.ordinality(of:.day,in:unit,for:date) ?? 0
        return (total,n)
    }
    func dates(month:Bool) -> [Date] {
        guard let interval = calendar.dateInterval(of:month ? .month:.weekOfYear,for:date),
              let start = calendar.dateInterval(of:.weekOfYear,for:interval.start)?.start else { return [] }
        return (0..<(month ? 42:7)).compactMap { calendar.date(byAdding:.day,value:$0,to:start) }
    }
    var digits: (hours:String,minutes:String,seconds:String) {
        (String(format:"%02d",int(.hour)),String(format:"%02d",int(.minute)),String(format:"%02d",int(.second)))
    }
    func format(_ style: Date.FormatStyle) -> String {
        var formatter = style
        formatter.timeZone = zone
        formatter.calendar = calendar
        formatter.locale = AppLanguage.current.locale
        return formatter.format(date)
    }
}

/// A local workday divided into real hours. Spring days have 23 cells and
/// autumn days 25. Every zone is evaluated at the same instant, including DST.
struct WorkdayBand {
    struct Cell: Identifiable {
        let id: Date
        let duration: TimeInterval
        let busy: Int
        let shared: Bool
        let now: Bool
    }
    let cells: [Cell]
    let best: DateInterval?

    init(local: WidgetCalendars, others: [TimeZone]) {
        let date = local.date
        let day = local.calendar.dateInterval(of: .day, for: date) ?? DateInterval(start: date, duration: 86400)
        let zones = Set([local.zone] + others)
        let calendars = zones.map { zone in
            var c = local.calendar
            c.timeZone = zone
            return c
        }
        var samples: [Cell] = []
        var time = day.start
        var start: Date?
        var longest: DateInterval?
        while time < day.end {
            let end = min(time.addingTimeInterval(3600), day.end)
            let count = calendars.filter { cal in
                let a = cal.component(.hour, from: time)
                let b = cal.component(.hour, from: end.addingTimeInterval(-1))
                return a >= 9 && a < 18 && b >= 9 && b < 18
            }.count
            let shared = count == calendars.count
            samples.append(Cell(id: time, duration: end.timeIntervalSince(time), busy: count,
                                shared: shared, now: time <= date && date < end))
            if shared {
                let run = start ?? time
                start = run
                let candidate = DateInterval(start: run, end: end)
                if candidate.duration > (longest?.duration ?? 0) { longest = candidate }
            } else { start = nil }
            time = end
        }
        cells = samples
        best = longest
    }

    static func difference(_ zone: TimeZone, from base: TimeZone, at date: Date) -> String {
        let minutes = (zone.secondsFromGMT(for: date) - base.secondsFromGMT(for: date)) / 60
        let sign = minutes == 0 ? "±" : minutes > 0 ? "+" : "−"
        return sign + String(abs(minutes)/60) + (minutes%60 == 0 ? "" : String(format:":%02d",abs(minutes)%60))
    }
}

enum UnitFamily: String, CaseIterable {
    case length, mass, volume, temperature, speed, area, time, data, height
    var title: String {
        switch self {
        case .length:tr("Довжина","Length")
        case .mass:tr("Маса","Mass")
        case .volume:tr("Об’єм","Volume")
        case .temperature:tr("Температура","Temperature")
        case .speed:tr("Швидкість","Speed")
        case .area:tr("Площа","Area")
        case .time:tr("Час","Time")
        case .data:tr("Дані","Data")
        case .height:tr("Зріст","Height")
        }
    }
    var units:[(String,Double)] {
        switch self {
        case .length: [("m",1),("ft",0.3048),("cm",0.01),("in",0.0254),("km",1000),("mi",1609.344),("yd",0.9144),("mm",0.001)]
        case .mass: [("kg",1),("lb",0.45359237),("g",0.001),("oz",0.028349523125),("t",1000)]
        case .volume: [("L",1),("US gal",3.785411784),("mL",0.001),("fl oz",0.02957352956),("m³",1000)]
        case .temperature: [("°C",1),("°F",1),("K",1)]
        case .speed: [("km/h",1),("mph",1.609344),("m/s",3.6),("kn",1.852)]
        case .area: [("m²",1),("ft²",0.09290304),("ha",10000),("ac",4046.8564224),("km²",1000000)]
        case .time: [("s",1),("min",60),("h",3600),("days",86400),("ms",0.001)]
        case .data: [("MB",1000000),("GB",1000000000),("B",1),("KiB",1024),("MiB",1048576),("GiB",1073741824),("TB",1e12)]
        case .height: [("cm",1),("ft + in",2.54)]
        }
    }
    func convert(_ text:String,from:Int,to:Int) -> String? {
        let choices = units
        guard choices.indices.contains(from),choices.indices.contains(to) else { return nil }
        // "1,000" in the American way and "1 000" in the Ukrainian one are a thousand, also when the converter wrote them itself.
        let group = NSRegularExpression.escapedPattern(for:Locale.current.groupingSeparator ?? ",")
        let plain = text.replacingOccurrences(of:"(?<=\\d)(?:\(group)|\\h)(?=\\d{3}(?:\\D|$))",with:"",options:.regularExpression)
        let parts = plain.replacingOccurrences(of:",",with:".").split(whereSeparator:{ " '′\"″".contains($0) })
        guard let part = parts.first,var number = Double(part),number.isFinite,abs(number) < 1e12 else { return nil }
        if self == .height && from == 1 {
            guard number >= 0,parts.count <= 2 else { return nil }
            if parts.count == 2 {
                guard let inches = Double(parts[1]),inches >= 0,inches < 12 else { return nil }
                number = number*12+inches
            } else { number *= 12 }
        } else if parts.count != 1 { return nil }
        if self == .temperature {
            if from == 1 { number = (number-32)*5/9 } else if from == 2 { number -= 273.15 }
            if to == 1 { number = number*9/5+32 } else if to == 2 { number += 273.15 }
        } else { number *= choices[from].1 / choices[to].1 }
        if self == .height && to == 1 {
            guard number >= 0 else { return nil }
            let inch = Int(number.rounded())
            return "\(inch/12)′ \(inch%12)″"
        }
        return number.formatted(.number.precision(.significantDigits(1...9)))
    }
}
