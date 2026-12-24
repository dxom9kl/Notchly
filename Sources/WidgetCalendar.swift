import AppKit
import SwiftUI
import EventKit
import Combine

@MainActor
final class DockCalendar: ObservableObject {
    struct Event: Identifiable, Equatable {
        var id: String
        var title: String
        var start,end: Date
        var allDay: Bool
        var place: String?
        var link: URL?
        var calendar: String
        var color:Color = .blue
        var status: String { allDay ? tr("Увесь день","All day"):start.formatted(date:.omitted,time:.shortened) }
    }
    struct Reminder: Identifiable,Equatable {
        var id: String
        var title: String
        var due: Date?
        var completed = false
    }
    @Published private(set) var events: [Event] = []
    @Published private(set) var reminders: [Reminder] = []
    @Published private(set) var calendars: [(String,String)] = []
    @Published private(set) var access = EKEventStore.authorizationStatus(for:.event) == .fullAccess
    @Published private(set) var tasks = EKEventStore.authorizationStatus(for:.reminder) == .fullAccess
    @Published var issue: String?
    private lazy var store = EKEventStore()
    private var active = Set<DockWidget>()
    private var next: Task<Void,Never>?
    private var changes: AnyCancellable?
    private var requestID: UUID?
    private var fetching: Any?

    func request(_ reminders:Bool) {
        Task {
            do {
                let ok:Bool
                if reminders { ok = try await store.requestFullAccessToReminders() }
                else { ok = try await store.requestFullAccessToEvents() }
                if !ok { issue = tr("Надай доступ у Системних параметрах.","Grant access in System Settings.") }
                else { issue = nil }
                refresh()
            } catch { issue = error.localizedDescription }
        }
    }
    func use(_ ids:Set<DockWidget>) {
        let needed = ids.intersection([.nextEvent,.agenda,.twoEvents,.meeting,.calendar,.week,.tasks])
        guard needed != active else { return }
        active = needed
        if active.isEmpty {
            changes = nil; next?.cancel()
            if let fetching { store.cancelFetchRequest(fetching) }
            fetching = nil; requestID = nil
            if !events.isEmpty { events.removeAll() }
            if !reminders.isEmpty { reminders.removeAll() }
            return
        }
        changes = NotificationCenter.default.publisher(for:.EKEventStoreChanged,object:store)
            .debounce(for:.milliseconds(360),scheduler:DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
        refresh()
    }
    func refresh() {
        next?.cancel()
        access = EKEventStore.authorizationStatus(for:.event) == .fullAccess
        tasks = EKEventStore.authorizationStatus(for:.reminder) == .fullAccess
        if access && !active.subtracting([.tasks]).isEmpty {
            let now = Date()
            let all = store.calendars(for:.event)
            calendars = all.map { ($0.calendarIdentifier,$0.title) }
            let until = Calendar.current.date(byAdding:.day,value:14,to:now) ?? now+14*86400
            events = query(start:Calendar.current.startOfDay(for:now),end:until,since:now,all:all,limit:150)
            next = Task { [weak self] in
                do { try await Task.sleep(for:.seconds(90),tolerance:.seconds(6)) } catch { return }
                self?.refresh()
            }
        } else { events = []; calendars = [] }
        if let fetching { store.cancelFetchRequest(fetching); self.fetching = nil }
        requestID = nil
        if tasks && active.contains(.tasks) {
            let id = UUID(); requestID = id
            let predicate = store.predicateForIncompleteReminders(withDueDateStarting:nil,ending:nil,calendars:nil)
            fetching = store.fetchReminders(matching:predicate) { [weak self] result in
                let list = (result ?? []).map { item in
                    Reminder(id:item.calendarItemIdentifier,title:item.title ?? "",due:item.dueDateComponents?.date)
                }.sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
                Task { @MainActor in
                    guard let self, self.requestID == id else { return }
                    self.reminders = list; self.fetching = nil
                }
            }
        } else { reminders = [] }
    }
    private func query(start:Date,end:Date,since:Date,all:[EKCalendar],limit:Int) -> [Event] {
        guard !all.isEmpty, end > start else { return [] }
        let predicate = store.predicateForEvents(withStart:start,end:end,calendars:all)
        return store.events(matching:predicate).filter { $0.endDate > since && $0.status != .canceled }
                .sorted { $0.startDate < $1.startDate }.prefix(limit).map { event in
                    let link = [event.url,event.location.flatMap(URL.init(string:))].compactMap { $0 }.first {
                        ["https","http"].contains($0.scheme?.lowercased() ?? "") && $0.host != nil
                    }
                    return Event(id:event.calendarItemIdentifier+"-"+String(event.startDate.timeIntervalSince1970),
                                 title:event.title ?? "",start:event.startDate,end:event.endDate,allDay:event.isAllDay,
                                 place:event.location,link:link,calendar:event.calendar.calendarIdentifier,
                                 color:event.calendar.cgColor.map { Color(cgColor:$0) } ?? .blue)
                }
    }
    func month(_ dates:[Date],entry:DockEntry) -> [Event] {
        guard access,!active.isEmpty,let start = dates.first,let last = dates.last,
              let end = Calendar.current.date(byAdding:.day,value:1,to:last) else { return [] }
        let selected = entry.options["calendar"] ?? ""
        let all = store.calendars(for:.event).filter { selected.isEmpty || $0.calendarIdentifier == selected }
        return query(start:start,end:end,since:start,all:all,limit:1200).filter { entry.widget != .meeting || !$0.allDay }
    }
    func list(_ entry:DockEntry) -> [Event] {
        let selected = entry.options["calendar"]
        let items = events.filter { (selected == nil || selected == "" || selected == $0.calendar) && $0.end > Date() }
        if entry.widget == .meeting { return items.filter { !$0.allDay } }
        return items
    }
    @discardableResult
    func add(_ title:String) -> Bool {
        let name = title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty,tasks,let calendar = store.defaultCalendarForNewReminders() else { return false }
        let item = EKReminder(eventStore:store)
        item.calendar = calendar; item.title = name
        do { try store.save(item,commit:true); issue = nil; refresh(); return true }
        catch { issue = error.localizedDescription; return false }
    }
    func complete(_ id:String) {
        guard tasks,let item = store.calendarItem(withIdentifier:id) as? EKReminder else { return }
        item.isCompleted = true
        do { try store.save(item,commit:true); issue = nil; refresh() }
        catch { issue = error.localizedDescription }
    }
}

struct DockCalendarFace: View {
    @ObservedObject var data: DockCalendar
    let entry: DockEntry
    let size: CGSize
    var body: some View {
        let w = entry.widget
        let unit = min(size.width,size.height)
        let list = data.list(entry)
        if w == .tasks {
            ZStack {
                Image(systemName:"checklist").font(.system(size:unit*0.56))
                if data.tasks {
                    Text("\(data.reminders.count)").font(.system(size:unit*0.22,weight:.bold))
                        .padding(3).background(Color.blue,in:Capsule()).offset(x:unit*0.31,y:unit*0.24)
                }
            }
        } else {
            let horizontal = size.width >= 1.4*unit
            let layout = horizontal ? AnyLayout(HStackLayout(spacing:6)):AnyLayout(VStackLayout(spacing:2))
            layout {
                if w == .agenda {
                    TimelineView(.everyMinute) { now in
                        let date = WidgetCalendars(now.date)
                        VStack(spacing:0) {
                            Text(date.format(.dateTime.weekday(.abbreviated)).uppercased())
                                .font(.system(size:unit*0.17,weight:.bold)).foregroundStyle(.red)
                            Text(date.format(.dateTime.day())).font(.system(size:unit*0.39,weight:.bold,design:.rounded))
                        }.frame(width:unit*0.76,height:unit*0.78).background(.primary.opacity(0.09),in:RoundedRectangle(cornerRadius:unit*0.15))
                    }
                }
                else if w != .twoEvents { Image(systemName:entry.glyph).font(.system(size:unit*0.44)) }
                VStack(alignment:.leading,spacing:2) {
                    if let event = list.first {
                        Text(event.title).fontWeight(.semibold)
                        if w == .twoEvents && list.count > 1 { Text(list[1].title).opacity(0.75) }
                        else if w == .meeting,let place = event.place { Text(event.status+"  ·  "+place).opacity(0.7) }
                        else { Text(event.status).opacity(0.7).monospacedDigit() }
                    } else {
                        Text(data.access ? tr("Вільно","Free"):tr("Календар","Calendar","Календарь")).fontWeight(.semibold)
                        if !data.access { Text(tr("Дати доступ","Allow access","Дать доступ")).opacity(0.64) }
                    }
                }.font(.system(size:unit*0.24)).lineLimit(1).minimumScaleFactor(0.63)
            }
        }
    }
}

struct DockCalendarPanel: View {
    @ObservedObject var data: DockCalendar
    let entry:DockEntry
    @State private var month = Date()
    @State private var text = ""
    @State private var chosen:Date?
    private var tasks:Bool { entry.widget == .tasks }
    @State private var monthItems:[DockCalendar.Event] = []
    @State private var hovered = false
    private var dates: [Date] { WidgetCalendars(month).dates(month:true) }
    private var info:Date { chosen ?? .now }
    private var rows: [DockCalendar.Event] {
        if let chosen,let day = Calendar.current.dateInterval(of:.day,for:chosen) {
            return monthItems.filter { $0.start < day.end && $0.end > day.start }
        }
        return data.list(entry)
    }

    var body: some View {
        Group {
            if tasks { agenda }
            else {
                HStack(alignment:.top,spacing:18) {
                    agenda.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                    calendar.frame(width:232)
                }.padding(.horizontal,18).padding(.vertical,13)
            }
        }.onAppear { data.refresh(); refreshMonth() }
            .onChange(of:month) { _,_ in refreshMonth() }
            .onChange(of:data.events) { _,_ in refreshMonth() }
            .onChange(of:data.access) { _,_ in refreshMonth() }
    }

    private func refreshMonth() {
        if !tasks { monthItems = data.month(dates,entry:entry) }
    }
    private var agenda: some View {
        VStack(alignment:.leading,spacing:6) {
            if !tasks {
                let now = WidgetCalendars(info)
                HStack(spacing:5) {
                    Button { month = Date(); chosen = nil } label: {
                        Text(now.format(.dateTime.weekday(.abbreviated)).uppercased()).foregroundStyle(.red)
                    }
                    Text(now.format(.dateTime.day()))
                    Text("W"+String(now.int(.weekOfYear))).foregroundStyle(.orange)
                    Spacer()
                    Button(action:openCalendar) { Image(systemName:"arrow.up.forward.app") }
                        .help(tr("Відкрити Календар","Open Calendar","Открыть Календарь")).foregroundStyle(.secondary)
                }.font(.system(size:11,weight:.bold)).buttonStyle(.plain).frame(height:17)
            }
            if let issue = data.issue { Text(issue).font(.caption).foregroundStyle(.orange) }
            if tasks ? !data.tasks:!data.access {
                WidgetAccess(icon:tasks ? "checklist":"calendar",name:tasks ? tr("Нагадування","Reminders","Напоминания"):tr("Календар","Calendar","Календарь"),
                             URLKey:tasks ? "Privacy_Reminders":"Privacy_Calendars") { data.request(tasks) }
            } else if tasks { taskList }
            else { events }
        }
    }
    private var calendar:some View {
        let marked = Set(monthItems.map { Calendar.current.startOfDay(for:$0.start) })
        return VStack(spacing:6) {
            HStack(spacing:11) {
                if hovered {
                    Button { move(-1) } label: { Image(systemName:"chevron.left") }
                    Button { move(1) } label: { Image(systemName:"chevron.right") }
                    Text(WidgetCalendars(month).format(.dateTime.year())).foregroundStyle(.secondary)
                }
                Spacer()
                Button { month = Date(); chosen = nil } label: {
                    Text(WidgetCalendars(month).format(.dateTime.month(.abbreviated)).uppercased()).foregroundStyle(.red)
                }
            }.buttonStyle(.plain).font(.system(size:11,weight:.bold)).frame(height:17)
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:3),count:7),spacing:2.5) {
                ForEach(Array(dates.prefix(7).enumerated()),id:\.offset) { _,d in
                    Text(WidgetCalendars(d).format(.dateTime.weekday(.narrow)).uppercased()).font(.system(size:10.5,weight:.semibold)).foregroundStyle(.secondary).frame(height:20)
                }
                ForEach(dates,id:\.self) { d in
                    let today = Calendar.current.isDateInToday(d)
                    let same = Calendar.current.isDate(month,equalTo:d,toGranularity:.month)
                    let active = chosen.map { Calendar.current.isDate(d,inSameDayAs:$0) } ?? false
                    Button { chosen = active ? nil:d } label: {
                        Text(String(Calendar.current.component(.day,from:d))).font(.system(size:12,weight:.semibold))
                            .frame(width:24,height:24)
                            .foregroundStyle(today ? Color.white:Color.primary)
                            .background(today ? Color.red:active ? Color.primary.opacity(0.23):.clear,in:Circle())
                            .overlay { if active { Circle().strokeBorder(.primary.opacity(0.6)) } }
                            .overlay(alignment:.bottom) {
                                if marked.contains(d) { Circle().fill(.primary.opacity(0.8)).frame(width:3,height:3) }
                            }
                            .opacity(same ? (Calendar.current.isDateInWeekend(d) && !today ? 0.58:1):0.23)
                    }.buttonStyle(.plain)
                }
            }
        }.onHover { hovered = $0 }
    }
    private func move(_ offset:Int) {
        let current = Calendar.current.dateInterval(of:.month,for:month)?.start ?? month
        month = Calendar.current.date(byAdding:.month,value:offset,to:current) ?? month
        chosen = month
    }
    private func openCalendar() {
        if let url = URL(string:"calshow:\(Int(info.timeIntervalSinceReferenceDate))") { NSWorkspace.shared.open(url) }
    }
    @ViewBuilder private var events: some View {
        let list = rows
        if list.isEmpty {
            VStack(spacing:8) {
                Image(systemName:"calendar.badge.checkmark").font(.title)
                Text(chosen == nil ? tr("Два тижні без подій","No events in the next 14 days","Нет событий на ближайшие 14 дней"):
                        tr("Вільний день","Nothing scheduled","Свободный день"))
                    .font(.callout).multilineTextAlignment(.center)
            }.foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
        } else {
            ScrollView {
                LazyVStack(alignment:.leading,spacing:5) {
                    ForEach(Array(list.enumerated()),id:\.element.id) { i,event in
                        if chosen == nil, !Calendar.current.isDate(event.start,inSameDayAs:i == 0 ? Date():list[i-1].start) {
                            Text(WidgetCalendars(event.start).format(.dateTime.weekday().month().day()).uppercased())
                                .font(.system(size:10.5,weight:.semibold)).foregroundStyle(.secondary).padding(.top,3)
                        }
                        HStack(spacing:6) {
                            Capsule().fill(event.color).frame(width:3,height:25)
                            VStack(alignment:.leading,spacing:1) {
                                Text(event.title).font(.system(size:12.5,weight:.semibold))
                                if event.allDay { Text(event.status).font(.caption) }
                                else {
                                    let start = WidgetCalendars(event.start).format(.dateTime.hour().minute())
                                    let end = WidgetCalendars(event.end).format(.dateTime.hour().minute())
                                    Text(start+" – "+end).font(.system(size:11,weight:.medium))
                                }
                            }.lineLimit(1)
                            Spacer()
                            if let url = event.link {
                                Link(destination:url) { Image(systemName:"video.fill").padding(5) }.help(url.host ?? "")
                            }
                        }.padding(.horizontal,7).padding(.vertical,6)
                            .foregroundStyle(event.color).background(event.color.opacity(0.18),in:RoundedRectangle(cornerRadius:7))
                            .help(event.place ?? event.title)
                    }
                }
            }.scrollIndicators(.hidden)
        }
    }
    @ViewBuilder private var taskList:some View {
        HStack {
            TextField(tr("Нове нагадування","Add a reminder"),text:$text).textFieldStyle(.roundedBorder).onSubmit { add() }
            Button(action:add) { Image(systemName:"plus") }.disabled(text.isEmpty)
        }
        ScrollView {
            ForEach(data.reminders) { item in
                DockAction(title:item.title,symbol:"circle",detail:item.due?.formatted(date:.numeric,time:.omitted)) { data.complete(item.id) }
            }
            if data.reminders.isEmpty { Text(tr("Усе виконано","All caught up")).foregroundStyle(.secondary) }
        }
    }
    private func add() { if data.add(text) { text = "" } }
}

struct WidgetAccess: View {
    let icon: String
    let name: String
    let URLKey: String
    let request: () -> Void
    var body: some View {
        VStack(spacing:9) {
            Label(name,systemImage:icon).font(.headline)
            Text(tr("Для віджета потрібен твій дозвіл.","This widget needs your permission.")).foregroundStyle(.secondary).font(.callout)
            HStack {
                Button(tr("Дозволити…","Allow…"),action:request)
                Button(tr("Параметри…","Settings…")) {
                    if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?"+URLKey) { NSWorkspace.shared.open(url) }
                }.buttonStyle(.link)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}
