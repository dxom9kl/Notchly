import Foundation

struct AgendaBook:Identifiable,Equatable,Sendable {
    var id:String
    var title:String
    var writable:Bool
    var standard = false
}

struct AgendaEvent:Identifiable,Equatable,Sendable {
    var id:String
    var title:String
    var start,end:Date
    var allDay = false
    var place:String?
    var link:URL?
    var calendar:String
    var tint:UInt32 = 0x74bafb
}

struct AgendaReminder:Identifiable,Equatable,Sendable {
    var id:String
    var title:String
    var due:Date?
    var calendar:String
}

struct AgendaSnapshot:Equatable,Sendable {
    var access = false
    var tasks = false
    var calendars:[AgendaBook] = []
    var lists:[AgendaBook] = []
    var events:[AgendaEvent] = []
    var reminders:[AgendaReminder] = []
}

enum AgendaAction:Equatable,Sendable {
    case create(book:String,title:String,start:Date,end:Date)
    case remind(book:String,title:String)
    case finish(book:String,item:String)

    var reminder:Bool { if case .create = self { return false };return true }
    var target:String {
        switch self {
        case .create(let id,_,_,_),.remind(let id,_),.finish(let id,_):id
        }
    }
    func valid(in books:[AgendaBook]) -> Bool {
        guard !target.isEmpty,books.contains(where:{ $0.id == target && $0.writable }) else { return false }
        func validTitle(_ title:String) -> Bool {
            title.utf8.count <= 4096 && !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        }
        switch self {
        case .create(_,let name,let start,let end):
            let duration = end.timeIntervalSince(start)
            return validTitle(name) && duration.isFinite && (60...86400).contains(duration)
        case .remind(_,let name):return validTitle(name)
        case .finish(_,let item):return !item.isEmpty
        }
    }
}

enum AgendaRules {
    static func target(in books:[AgendaBook],selected:String) -> String? {
        if !selected.isEmpty { return books.first { $0.id == selected && $0.writable }?.id }
        return books.first { $0.standard && $0.writable }?.id ?? books.first(where:\.writable)?.id
    }
    static func ordered(_ events:[AgendaEvent],calendar:Calendar = .current) -> [AgendaEvent] {
        events.sorted { lhs,rhs in
            // Timed appointments take priority on the same day. Stable
            // tie-breaking avoids flicker when EventKit returns a new order.
            if lhs.allDay != rhs.allDay && calendar.isDate(lhs.start,inSameDayAs:rhs.start) { return !lhs.allDay }
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            if lhs.end != rhs.end { return lhs.end < rhs.end }
            if lhs.calendar != rhs.calendar { return lhs.calendar < rhs.calendar }
            return lhs.id < rhs.id
        }
    }
    static func upcoming(_ events:[AgendaEvent],after now:Date,calendar:String,meetings:Bool) -> [AgendaEvent] {
        let result = events.filter {
            $0.end > now && (calendar.isEmpty || $0.calendar == calendar) && (!meetings || !$0.allDay)
        }
        // An all-day or multi-day item must not displace the next call.
        func long(_ event:AgendaEvent) -> Bool { event.allDay || event.end.timeIntervalSince(event.start) >= 86400 }
        return result.filter { !long($0) } + result.filter(long)
    }
    static func day(_ events:[AgendaEvent],on day:Date,calendar:Calendar = .current) -> [AgendaEvent] {
        guard let range = calendar.dateInterval(of:.day,for:day) else { return [] }
        return events.filter { $0.start < range.end && $0.end > range.start }
    }
    static func marked(_ events:[AgendaEvent],dates:[Date],calendar:Calendar = .current) -> Set<Date> {
        var result = Set<Date>()
        guard let first = dates.first,let last = dates.last else { return [] }
        for item in events where item.end > first {
            var cursor = max(first,calendar.startOfDay(for:item.start))
            while cursor <= last,cursor < item.end {
                result.insert(cursor)
                guard let next = calendar.date(byAdding:.day,value:1,to:cursor),next > cursor else { break }
                cursor = next
            }
        }
        return result
    }
    /// Invitations of Google Meet and Teams often have the link in the notes only. Other addresses there are no calls.
    static func meetingURL(_ url:URL?,_ location:String?,_ notes:String? = nil) -> URL? {
        let rooms = ["meet.google.com","zoom.us","teams.microsoft.com","teams.live.com","webex.com"]
        let calls = links(notes).filter { link in rooms.contains { link.host == $0 || link.host?.hasSuffix("."+$0) == true } }
        return ([url].compactMap { $0 }+links(location)+calls).first {
            ["https","http"].contains($0.scheme?.lowercased() ?? "") && $0.user == nil && $0.password == nil && $0.host?.isEmpty == false
        }
    }
    private static func links(_ text:String?) -> [URL] {
        guard let text,let finder = try? NSDataDetector(types:NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        return finder.matches(in:text,range:NSRange(text.startIndex...,in:text)).filter {
            Range($0.range,in:text).map { text[$0].lowercased().hasPrefix("http") } == true
        }.compactMap(\.url)
    }
    static func initialTime(on date:Date,now:Date = Date(),calendar:Calendar = .current) -> Date {
        let morning = calendar.date(bySettingHour:9,minute:0,second:0,of:date) ?? date
        if calendar.isDate(date,inSameDayAs:now),let base = calendar.dateInterval(of:.hour,for:now) {
            let proposed = calendar.component(.minute,from:now) < 30 ? base.start+1800:base.end
            if calendar.isDate(proposed,inSameDayAs:date) { return proposed }
            return now
        }
        return morning
    }
}

protocol AgendaProvider:Sendable {
    func authorize(reminders:Bool) async throws -> Bool
    func snapshot(from:Date,until:Date,events:Bool,reminders:Bool) async throws -> AgendaSnapshot
    func save(_ action:AgendaAction) async throws
}
