import SwiftUI
import AppKit

struct AgendaPicker:View {
    var books:[AgendaBook]
    var all:Bool
    @Binding var selected:String

    var body:some View {
        Picker("",selection:$selected) {
            if all { Text(tr("Усі","All","Все")).tag("") }
            if !selected.isEmpty && !books.contains(where:{ $0.id == selected }) {
                Text(tr("Недоступно","Unavailable","Недоступно")).tag(selected)
            }
            ForEach(books) { book in
                Text(book.title+(book.writable ? "":" · "+tr("Читання","Read only","Чтение"))).tag(book.id)
            }
        }.labelsHidden().pickerStyle(.menu).controlSize(.small)
            .accessibilityLabel(tr("Список або календар","List or calendar","Список или календарь"))
    }
}

struct AgendaComposer:View {
    @ObservedObject var data:DockCalendar
    @Binding var book:String
    let cancel:()->Void
    @State var start:Date
    @State private var duration = 30
    @State private var name = ""
    @FocusState private var focus:Bool

    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(tr("Нова подія","New event","Новое событие")).font(.headline)
                Spacer()
                Button(action:cancel) { Image(systemName:"xmark.circle") }.buttonStyle(.plain)
                    .help(tr("Скасувати","Cancel")).disabled(data.saving)
            }
            TextField(tr("Назва","Title","Название"),text:$name)
                .textFieldStyle(.roundedBorder).focused($focus)
            AgendaPicker(books:data.calendars.filter(\.writable),all:false,selected:$book)
            HStack {
                DatePicker("",selection:$start,displayedComponents:[.hourAndMinute])
                    .labelsHidden().datePickerStyle(.field).accessibilityLabel(tr("Початок","Starts","Начало"))
                Spacer(minLength:4)
                Picker("",selection:$duration) {
                    ForEach([15,30,45,60,90,120],id:\.self) { m in Text("\(m) "+tr("хв","min","мин")).tag(m) }
                }.labelsHidden().frame(maxWidth:93).accessibilityLabel(tr("Тривалість","Duration","Длительность"))
            }.font(.callout)
            HStack {
                Text(start,format:.dateTime.day().month()).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(tr("Зберегти","Save")) { data.commit(action,done:cancel) }
                    .buttonStyle(.borderedProminent)
                    .disabled(data.saving || !action.valid(in:data.calendars) || !data.access)
            }
        }.controlSize(.small).onAppear { focus = true }
    }
    private var action:AgendaAction {
        .create(book:book,title:name,start:start,end:start+Double(duration*60))
    }
}

struct AgendaEventRow:View {
    let event:AgendaEvent
    let details:Bool
    let tap:()->Void
    private var span:String {
        guard !event.allDay else { return event.status }
        let start = WidgetCalendars(event.start).format(.dateTime.hour().minute())
        let end = WidgetCalendars(event.end).format(.dateTime.hour().minute())
        return start+" – "+end
    }
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(spacing:6) {
                Button(action:tap) {
                    HStack(spacing:7) {
                        Capsule().fill(event.color).frame(width:3,height:26)
                        VStack(alignment:.leading,spacing:2) {
                            Text(event.title).font(.system(size:12.5,weight:.semibold)).lineLimit(details ? 5:1)
                            Text(span).font(.system(size:11,weight:.medium)).monospacedDigit()
                        }
                        Spacer(minLength:1)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                 .accessibilityHint(tr("Показати подробиці","Show details","Показать подробности"))
                if let url = event.link {
                    Link(destination:url) { Image(systemName:"video.fill").padding(5) }.help(url.host ?? "")
                        .accessibilityLabel(tr("Відкрити посилання","Open link","Открыть ссылку"))
                }
            }
            if details {
                Text(event.start,format:.dateTime.weekday().day().month()).font(.caption)
                if let place = event.place,!place.isEmpty,place != event.link?.absoluteString {
                    Label(place,systemImage:"location").lineLimit(3).font(.caption)
                }
                if let link = event.link,let host = link.host {
                    Link(destination:link) { Label(host,systemImage:"arrow.up.right") }.font(.caption)
                }
            }
        }.padding(.horizontal,7).padding(.vertical,6).foregroundStyle(event.color)
            .background(event.color.opacity(0.16),in:RoundedRectangle(cornerRadius:8))
            .help(event.place ?? event.title)
    }
}
