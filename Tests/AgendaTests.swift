import Foundation

@main
struct AgendaTests {
    static func main() {
        let books = [
            AgendaBook(id:"1",title:"Read only",writable:false,standard:true),
            .init(id:"2",title:"Personal",writable:true),
            .init(id:"3",title:"Work",writable:true,standard:true)
        ]
        precondition(AgendaRules.target(in:books,selected:"") == "3")
        precondition(AgendaRules.target(in:books,selected:"1") == nil)
        precondition(AgendaRules.target(in:books,selected:"missing") == nil)
        precondition(AgendaRules.target(in:books,selected:"2") == "2")
        precondition(AgendaRules.target(in:[books[0]],selected:"") == nil)
        let start = Date(timeIntervalSince1970:1770000000)
        for name in [""," ","\n\t",String(repeating:"Ю",count:2049),"Release 2.0"] {
            for id in ["","1","2","3","4"] {
                let yes = (id == "2" || id == "3") && name == "Release 2.0"
                precondition(AgendaAction.remind(book:id,title:name).valid(in:books) == yes)
                precondition(AgendaAction.create(book:id,title:name,start:start,end:start+1200).valid(in:books) == yes)
            }
        }
        for delta:Double in [-1,0,30,.nan,.infinity,86401] {
            precondition(!AgendaAction.create(book:"2",title:"Meeting",start:start,end:start+delta).valid(in:books))
        }
        precondition(!AgendaAction.finish(book:"2",item:"").valid(in:books))
        precondition(!AgendaAction.finish(book:"1",item:"read").valid(in:books))
        precondition(AgendaAction.finish(book:"2",item:"200").valid(in:books))
        for invalid in ["file:///tmp/document","myapp://run","ftp://example.org/file","https://user:example@example.com","/app","https:bad"] {
            precondition(AgendaRules.meetingURL(URL(string:invalid),nil) == nil)
        }
        let link = URL(string:"https://example.org/room")!
        precondition(AgendaRules.meetingURL(nil,link.absoluteString) == link)
        precondition(AgendaRules.meetingURL(link,"Office") == link)
        // A room behind the address isn't a part of it, and an invitation may have its link only in the notes.
        let zoom = URL(string:"https://us02web.zoom.us/j/1?pwd=a")!
        precondition(AgendaRules.meetingURL(nil,"Zoom: "+zoom.absoluteString+", Room 4") == zoom)
        precondition(AgendaRules.meetingURL(nil,"Office","Agenda: https://example.org/doc\nJoin: https://meet.google.com/abc-defg-hij")?.host == "meet.google.com")
        precondition(AgendaRules.meetingURL(nil,nil,"Read https://example.org/doc first") == nil)
        // A fair of a whole week doesn't hide the call of today.
        let monday = Date(timeIntervalSince1970:1_800_000_000)
        let fair = AgendaEvent(id:"fair",title:"Fair",start:monday,end:monday+4*86400,calendar:"1")
        let call = AgendaEvent(id:"call",title:"Call",start:monday+7200,end:monday+9000,calendar:"1")
        precondition(AgendaRules.upcoming([fair,call],after:monday+60,calendar:"",meetings:true).map(\.id) == ["call","fair"])
        var calendar = Calendar(identifier:.gregorian)
        for zone in ["Europe/Berlin","America/New_York","Asia/Kathmandu","Australia/Lord_Howe","Pacific/Auckland","UTC"] {
            calendar.timeZone = TimeZone(identifier:zone)!
            for weekday in [1,2,7] {
                calendar.firstWeekday = weekday
                let base = calendar.date(from:.init(year:2026,month:1,day:1))!
                for n in 0...365 {
                    let day = calendar.date(byAdding:.day,value:n,to:base)!
                    let prior = calendar.date(byAdding:.day,value:-1,to:day)!
                    let tomorrow = calendar.date(byAdding:.day,value:1,to:day)!
                    let at = AgendaRules.initialTime(on:day,now:prior,calendar:calendar)
                    precondition(calendar.component(.hour,from:at) == 9 && calendar.isDate(at,inSameDayAs:day))
                    let quarter = AgendaRules.initialTime(on:day,now:at+60,calendar:calendar)
                    precondition(quarter.timeIntervalSince(at) == 1800)
                    let a = AgendaEvent(id:"A",title:"1",start:at,end:at+1800,calendar:"2")
                    let b = AgendaEvent(id:"B",title:"2",start:at,end:at+1800,calendar:"2")
                    let dayOff = AgendaEvent(id:"C",title:"Day",start:day,end:tomorrow,allDay:true,calendar:"1")
                    let overnight = AgendaEvent(id:"D",title:"Late",start:tomorrow-1800,end:tomorrow+1200,calendar:"3")
                    let rows = AgendaRules.ordered([b,dayOff,overnight,a],calendar:calendar)
                    precondition(rows.map(\.id) == ["A","B","D","C"])
                    precondition(AgendaRules.upcoming(rows,after:day,calendar:"2",meetings:false).map(\.id) == ["A","B"])
                    precondition(AgendaRules.upcoming(rows,after:a.end,calendar:"",meetings:true).map(\.id) == ["D"])
                    precondition(AgendaRules.day(rows,on:tomorrow,calendar:calendar).map(\.id) == ["D"])
                    precondition(AgendaRules.day(rows,on:prior,calendar:calendar).isEmpty)
                    let marked = AgendaRules.marked(rows,dates:[prior,day,tomorrow],calendar:calendar)
                    precondition(marked == [day,tomorrow])
                    let widget = WidgetCalendars(day,zone:zone,calendar:calendar)
                    let week = widget.dates(month:false)
                    precondition(week.count == 7 && week.contains(day))
                    precondition(calendar.component(.weekday,from:week[0]) == weekday)
                    precondition(calendar.dateComponents([.day],from:week[0],to:week[6]).day == 6)
                }
            }
        }
        print("PASS — 6,588 calendar days across 6 zones and 3 week starts, DST, year boundary, tied events, meetings, permissions and action validation")
    }
}
