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
            let predicate = store.predicateForEvents(withStart:Calendar.current.startOfDay(for:now),end:now+14*86400,calendars:all)
            events = store.events(matching:predicate).filter { $0.endDate > now && $0.status != .canceled }
                .sorted { $0.startDate < $1.startDate }.prefix(150).map { event in
                    let link = [event.url,event.location.flatMap(URL.init(string:))].compactMap { $0 }.first {
                        ["https","http"].contains($0.scheme?.lowercased() ?? "") && $0.host != nil
                    }
                    return Event(id:event.calendarItemIdentifier+"-"+String(event.startDate.timeIntervalSince1970),
                                 title:event.title ?? "",start:event.startDate,end:event.endDate,allDay:event.isAllDay,
                                 place:event.location,link:link,calendar:event.calendar.calendarIdentifier)
                }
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
                if w == .agenda { Text(Date().formatted(.dateTime.day())).font(.system(size:unit*0.49,weight:.bold,design:.rounded)) }
                else if w != .twoEvents { Image(systemName:entry.glyph).font(.system(size:unit*0.44)) }
                VStack(alignment:.leading,spacing:2) {
                    if let event = list.first {
                        Text(event.title).fontWeight(.semibold)
                        if w == .twoEvents && list.count > 1 { Text(list[1].title).opacity(0.75) }
                        else { Text(event.status).opacity(0.7).monospacedDigit() }
                    } else { Text(data.access ? tr("Вільно","Free"):entry.label) }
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
    private var dates: [Date] { WidgetCalendars(month).dates(month:true) }

    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            if !tasks { calendar }
            if let issue = data.issue { Text(issue).font(.caption).foregroundStyle(.orange) }
            if tasks ? !data.tasks:!data.access {
                WidgetAccess(icon:tasks ? "checklist":"calendar",name:tasks ? tr("Нагадування","Reminders"):tr("Календар","Calendar"),
                             URLKey:tasks ? "Privacy_Reminders":"Privacy_Calendars") { data.request(tasks) }
            } else if tasks { taskList }
            else { events }
        }.onAppear { data.refresh() }
    }
    private var calendar:some View {
        VStack(spacing:6) {
            HStack {
                Button { month = Date(); chosen = nil } label: { Text(month.formatted(.dateTime.month(.wide).year())).fontWeight(.semibold) }
                Spacer()
                Button { move(-1) } label: { Image(systemName:"chevron.left") }
                Button { move(1) } label: { Image(systemName:"chevron.right") }
            }.buttonStyle(.plain)
            LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:7),spacing:3) {
                ForEach(Array(dates.prefix(7)),id:\.self) { d in
                    Text(d.formatted(.dateTime.weekday(.narrow))).font(.caption).foregroundStyle(.secondary)
                }
                ForEach(dates,id:\.self) { d in
                    let today = Calendar.current.isDateInToday(d)
                    let same = Calendar.current.isDate(month,equalTo:d,toGranularity:.month)
                    let active = chosen.map { Calendar.current.isDate(d,inSameDayAs:$0) } ?? false
                    Button { chosen = active ? nil:d } label: {
                        Text(d.formatted(.dateTime.day())).font(.system(size:12,weight:today ? .bold:.regular))
                            .frame(width:24,height:22).background(today ? Color.blue:active ? Color.white.opacity(0.27):.clear,in:Capsule())
                            .opacity(same ? 1:0.42)
                    }.buttonStyle(.plain)
                }
            }
        }
    }
    private func move(_ offset:Int) {
        month = Calendar.current.date(byAdding:.month,value:offset,to:month) ?? month; chosen = nil
    }
    @ViewBuilder private var events: some View {
        Divider()
        let rows = data.list(entry).filter { e in chosen.map { Calendar.current.isDate(e.start,inSameDayAs:$0) } ?? true }
        if rows.isEmpty {
            Text(tr("Немає подій серед наступних 14 днів","No matching events in the next 14 days")).foregroundStyle(.secondary).font(.callout)
        }
        ScrollView {
            LazyVStack(alignment:.leading,spacing:8) {
                ForEach(rows) { event in
                    HStack {
                        VStack(alignment:.leading,spacing:3) {
                            Text(event.title).lineLimit(1).fontWeight(.medium)
                            Text(event.start.formatted(date:.abbreviated,time:.omitted)+" · "+event.status).font(.caption).foregroundStyle(.secondary)
                            if let place = event.place, event.link == nil { Text(place).lineLimit(1).font(.caption) }
                        }
                        Spacer()
                        if let url = event.link { Link(tr("Приєднатися","Join"),destination:url).help(url.host ?? "") }
                    }.padding(.horizontal,9).padding(.vertical,6).background(.white.opacity(0.07),in:RoundedRectangle(cornerRadius:10))
                }
            }
        }
        HStack {
            Spacer()
            Button(tr("Відкрити Календар","Open Calendar")) {
                let d = chosen ?? Date()
                if let url = URL(string:"calshow:\(Int(d.timeIntervalSinceReferenceDate))") { NSWorkspace.shared.open(url) }
            }.buttonStyle(.link)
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
