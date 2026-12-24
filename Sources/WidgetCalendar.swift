import AppKit
import SwiftUI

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
                    Text("\(data.reminders(entry.options["list"] ?? "").count)").font(.system(size:unit*0.22,weight:.bold))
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
                        if w == .twoEvents {
                            ForEach(list.prefix(2)) { next in
                                Text(next.when()+"  "+next.title).fontWeight(.semibold).monospacedDigit()
                            }
                        } else {
                            Text(event.title).fontWeight(.semibold)
                            if w == .meeting,let place = event.place { Text(event.when()+"  ·  "+place).opacity(0.7) }
                            else { Text(event.when()).opacity(0.7).monospacedDigit() }
                        }
                    } else {
                        Text(data.access ? tr("Вільно","Free"):tr("Календар","Calendar","Календарь")).fontWeight(.semibold)
                        if !data.access { Text(tr("Дати доступ","Allow access","Дать доступ")).opacity(0.64) }
                    }
                }.font(.system(size:unit*0.24)).lineLimit(1).minimumScaleFactor(0.63)
            }.padding(.horizontal,unit*(horizontal ? 0.14:0.07))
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
    var select:(String) -> Void = { _ in }
    @State private var hovered = false
    @State private var composing = false
    @State private var destination = ""
    @State private var selected = ""
    @State private var detail:String?
    @State private var identifier:UUID?
    private var dates:[Date] { WidgetCalendars(month).dates(month:true) }
    private var info:Date { chosen ?? .now }
    private var monthItems:[AgendaEvent] {
        data.monthEvents.filter { (selected.isEmpty || $0.calendar == selected) && (entry.widget != .meeting || !$0.allDay) }
    }
    private var rows:[AgendaEvent] {
        if let chosen { return AgendaRules.day(monthItems,on:chosen) }
        return data.state.events.filter { (selected.isEmpty || $0.calendar == selected) && (entry.widget != .meeting || !$0.allDay) }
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
        }.onAppear {
            selected = entry.options[tasks ? "list":"calendar"] ?? ""
            identifier = data.present(reminders:tasks,dates:dates)
        }.onDisappear { data.dismiss(identifier) }
        .onChange(of:month) { data.updateMonth(dates,for:identifier) }
        .onChange(of:data.zoneRevision) { data.updateMonth(dates,for:identifier) }
        .onChange(of:selected) { _,value in
            detail = nil
            if value != entry.options[tasks ? "list":"calendar"] ?? "" { select(value) }
        }
    }

    private var agenda: some View {
        VStack(alignment:.leading,spacing:6) {
            if !tasks {
                let now = WidgetCalendars(info)
                HStack(spacing:5) {
                    Button { month = Date(); chosen = nil; composing = false } label: {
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
            if data.busy && !(tasks ? data.tasks:data.access) {
                ProgressView().controlSize(.small).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if tasks ? !data.tasks:!data.access {
                WidgetAccess(icon:tasks ? "checklist":"calendar",name:tasks ? tr("Нагадування","Reminders","Напоминания"):tr("Календар","Calendar","Календарь"),
                             URLKey:tasks ? "Privacy_Reminders":"Privacy_Calendars") { data.request(tasks) }
            } else if tasks { taskList }
            else if composing {
                AgendaComposer(data:data,book:$destination,cancel:{ composing = false },start:AgendaRules.initialTime(on:info))
            } else {
                if !data.calendars.isEmpty {
                    HStack(spacing:6) {
                        AgendaPicker(books:data.calendars,all:true,selected:$selected)
                        if let id = AgendaRules.target(in:data.calendars,selected:selected) {
                            Button { destination = id; composing = true } label:{ Image(systemName:"plus.circle.fill") }
                                .buttonStyle(.plain).help(tr("Нова подія","New event","Новое событие"))
                        }
                    }
                }
                events
            }
        }
    }
    private var calendar:some View {
        let marked = AgendaRules.marked(monthItems,dates:dates)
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
        }.onHover { hovered = $0 }.disabled(composing)
    }
    private func move(_ offset:Int) {
        let current = Calendar.current.dateInterval(of:.month,for:month)?.start ?? month
        month = Calendar.current.date(byAdding:.month,value:offset,to:current) ?? month
        chosen = month
    }
    private func openCalendar() {
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.apple.iCal") { NSWorkspace.shared.open(app) }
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
                        AgendaEventRow(event:event,details:detail == event.id) {
                            detail = detail == event.id ? nil:event.id
                        }
                    }
                }
            }.scrollIndicators(.hidden)
        }
    }
    @ViewBuilder private var taskList:some View {
        let book = AgendaRules.target(in:data.lists,selected:selected)
        let tasks = data.reminders(selected)
        HStack {
            AgendaPicker(books:data.lists,all:true,selected:$selected)
            Button {
                if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.apple.reminders") {
                    NSWorkspace.shared.open(app)
                }
            } label: { Image(systemName:"arrow.up.forward.app") }
                .help(tr("Відкрити Нагадування","Open Reminders","Открыть Напоминания"))
        }
        if let book {
            HStack {
                TextField(tr("Нове нагадування","Add a reminder"),text:$text)
                    .textFieldStyle(.roundedBorder).onSubmit { add(book) }
                Button { add(book) } label: { Image(systemName:"plus") }
                    .disabled(data.saving || text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
            if selected.isEmpty,let list = data.lists.first(where:{ $0.id == book }) {
                Label(list.title,systemImage:"tray.and.arrow.down").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        } else {
            Label(tr("Лише для читання","Read only","Только чтение"),systemImage:"lock").font(.caption).foregroundStyle(.secondary)
        }
        ScrollView {
            LazyVStack(alignment:.leading,spacing:7) {
                ForEach(tasks) { item in
                    let action = AgendaAction.finish(book:item.calendar,item:item.id)
                    let mayEdit = action.valid(in:data.lists),ticked = data.finished[item.id] != nil
                    DockAction(title:item.title,symbol:ticked ? "checkmark.circle.fill":mayEdit ? "circle":"lock",detail:item.due?.formatted(date:.numeric,time:.omitted)) {
                        data.finish(item)
                    }.disabled(!mayEdit || data.saving || ticked).help(item.title)
                }
                if tasks.isEmpty && !data.busy { Text(tr("Усе виконано","All caught up")).foregroundStyle(.secondary) }
            }
        }
    }
    private func add(_ book:String) {
        let title = text
        guard !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        data.commit(.remind(book:book,title:title)) { if text == title { text = "" } }
    }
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
