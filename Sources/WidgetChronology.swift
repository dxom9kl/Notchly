import SwiftUI

/// One clock face opens three destinations. Timers launched here use the
/// same persisted WorkClock as their corresponding tile in the workspace.
struct WidgetChronology: View {
    @ObservedObject var data: WidgetDay
    @ObservedObject var store: DockStore
    let profile: UUID
    let entry: DockEntry
    @State private var selection: Page?
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var highlight

    enum Page: String, CaseIterable {
        case clock, timer, stopwatch
        var label: String {
            switch self {
            case .clock: tr("Годинник","Clock","Часы")
            case .timer: tr("Таймер","Timer","Таймер")
            case .stopwatch: tr("Секундомір","Stopwatch","Секундомер")
            }
        }
    }
    private var current: Page {
        if let selection { return selection }
        switch entry.widget {
        case .timer: return .timer
        case .stopwatch: return .stopwatch
        default: return .clock
        }
    }
    private var space: DockProfile { store.options.profiles.first { $0.id == profile } ?? store.options.active }

    var body: some View {
        VStack(spacing:13) {
            HStack(spacing:5) {
                ForEach(Page.allCases,id:\.self) { page in
                    Button { withAnimation(still ? nil:.snappy(duration:0.25)) { selection = page } } label: {
                        Text(page.label).font(.system(size:11.5,weight:.semibold))
                            .foregroundStyle(page == current ? Color.black:Color.primary.opacity(0.86))
                            .lineLimit(1).minimumScaleFactor(0.79)
                            .frame(maxWidth:.infinity).frame(height:26)
                            .background { if page == current { Capsule().fill(.white.opacity(0.9)).matchedGeometryEffect(id:"tab",in:highlight) } }
                            .background(.primary.opacity(0.10),in:Capsule())
                            .contentShape(Capsule())
                    }.buttonStyle(.plain)
                        .accessibilityAddTraits(page == current ? .isSelected:[])
                }
            }
            switch current {
            case .clock:
                WorldClockPanel(store:store,entry:entry)
            case .timer,.stopwatch:
                let type: DockWidget = current == .timer ? .timer:.stopwatch
                WidgetTimerPanel(data:data,entry:data.companion(type,source:entry,profile:space)).id(type)
            }
        }.padding(.horizontal,16).padding(.vertical,13)
    }
}

struct WorldClockPanel: View {
    @ObservedObject var store:DockStore
    let entry: DockEntry
    @State private var adding = false
    @State private var search = ""
    @State private var hovered: String?
    private let storage = "clock.cities"
    private static let zones = TimeZone.knownTimeZoneIdentifiers.sorted { name($0) < name($1) }
    private static func name(_ id:String) -> String {
        id.split(separator:"/").last.map(String.init)?.replacingOccurrences(of:"_",with:" ") ?? id
    }
    private var cities: [String] {
        (store.options.preferences[storage] ?? "America/New_York|Europe/London|Asia/Tokyo")
            .split(separator:"|").map(String.init).filter { TimeZone(identifier:$0) != nil }
    }
    private func save(_ new:[String]) { store.options.preferences[storage] = new.joined(separator:"|") }

    var body: some View {
        if adding {
            VStack(spacing:9) {
                HStack {
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField(tr("Місто чи часовий пояс","City or time zone","Город или часовой пояс"),text:$search)
                        .textFieldStyle(.plain)
                    Button { adding = false } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain)
                }.padding(8).background(.primary.opacity(0.09),in:Capsule())
                let exclude = Set(cities)
                ScrollView {
                    LazyVStack(spacing:3) {
                        ForEach(Self.zones.filter { !exclude.contains($0) && (search.isEmpty || $0.replacingOccurrences(of:"_",with:" ").localizedCaseInsensitiveContains(search)) },id:\.self) { id in
                            Button {
                                save(cities+[id]); adding = false
                            } label: {
                                HStack {
                                    Text(Self.name(id)).fontWeight(.medium)
                                    Spacer()
                                    Text(id.components(separatedBy:"/").first ?? "").foregroundStyle(.secondary)
                                    Image(systemName:"plus")
                                }.padding(6).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        } else {
            let cities = cities
            let zone = entry.options["zone"] ?? (entry.widget == .world ? "America/New_York":nil)
            TimelineView(.periodic(from:Date(),by:1)) { instant in
                let local = WidgetCalendars(instant.date,zone:zone)
                VStack(alignment:.leading,spacing:7) {
                    let time = local.format(.dateTime.hour().minute()), digits = time.prefix { $0.isNumber || $0 == ":" }
                    HStack(alignment:.firstTextBaseline,spacing:2) {
                        Text(digits)
                            .font(.system(size:36,weight:.semibold,design:.rounded)).monospacedDigit()
                        Text(":"+local.digits.seconds)
                            .font(.system(size:16,weight:.medium,design:.rounded)).monospacedDigit().foregroundStyle(.secondary)
                        Text(time.dropFirst(digits.count))
                            .font(.system(size:16,weight:.medium,design:.rounded)).foregroundStyle(.secondary)
                    }.lineLimit(1).minimumScaleFactor(0.8)
                    HStack {
                        Text(local.format(.dateTime.year().month().day()))
                        Spacer()
                        Text(local.dayShare.formatted(.percent.precision(.fractionLength(0)))+tr(" доби"," of the day"," дня"))
                    }.font(.system(size:11,weight:.medium)).foregroundStyle(.secondary)
                    GeometryReader { g in
                        Capsule().fill(.primary.opacity(0.14)).overlay(alignment:.leading) {
                            Capsule().fill(.primary.opacity(0.85)).frame(width:g.size.width*local.dayShare)
                        }
                    }.frame(height:4)
                    // Only the seconds above change once per second.
                    SharedWorkHours(date:Date(timeIntervalSince1970:floor(instant.date.timeIntervalSince1970/60)*60),
                                    zone:zone,cities:cities).equatable().padding(.top,6)
                    ScrollView {
                        VStack(spacing:1) {
                            ForEach(cities,id:\.self) { id in
                                row(WidgetCalendars(instant.date,zone:id),local:local,id:id)
                            }
                        }
                    }.scrollIndicators(.hidden)
                    Button { search = ""; adding = true } label: {
                        Label(tr("Додати місто","Add a city","Добавить город"),systemImage:"plus")
                            .font(.system(size:12,weight:.medium)).padding(.vertical,4)
                    }.buttonStyle(.plain).disabled(cities.count >= 20)
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
        }
    }
    private func row(_ clock:WidgetCalendars,local:WidgetCalendars,id:String) -> some View {
        let day = (6..<18).contains(clock.int(.hour))
        let diff = WorkdayBand.difference(clock.zone,from:local.zone,at:clock.date)
        let interval = clock.zone.secondsFromGMT(for:clock.date) - local.zone.secondsFromGMT(for:clock.date)
        let relative = local.calendar.startOfDay(for:clock.date.addingTimeInterval(Double(interval))).compare(local.calendar.startOfDay(for:clock.date))
        let hint = relative == .orderedSame ? "":relative == .orderedAscending ? tr(" · учора"," · Yesterday"," · вчера"):tr(" · завтра"," · Tomorrow"," · завтра")
        return HStack(spacing:9) {
            Image(systemName:day ? "sun.max.fill":"moon.fill").foregroundStyle(day ? Color.yellow:Color.secondary)
                .frame(width:16)
            VStack(alignment:.leading,spacing:1) {
                Text(Self.name(id)).font(.system(size:12.5,weight:.medium))
                Text(diff+tr(" год","h"," ч")+hint).foregroundStyle(.secondary).font(.system(size:10))
            }.lineLimit(1)
            Spacer()
            Text(clock.format(.dateTime.hour().minute())).font(.system(size:15,weight:.medium,design:.rounded)).monospacedDigit()
            if hovered == id {
                Button { remove(id) } label: { Image(systemName:"minus.circle") }.buttonStyle(.plain)
                    .accessibilityLabel(tr("Прибрати","Remove","Убрать"))
            }
        }.frame(height:38).contentShape(Rectangle())
            .onHover { hover in if hover { hovered = id } else if hovered == id { hovered = nil } }
            .contextMenu { Button(tr("Прибрати","Remove","Убрать")) { remove(id) } }
    }
    private func remove(_ id:String) { save(cities.filter { $0 != id }) }
}

private struct SharedWorkHours:View, Equatable {
    let date:Date
    let zone:String?
    let cities:[String]
    var body:some View {
        let local = WidgetCalendars(date,zone:zone)
        let band = WorkdayBand(local:local,others:cities.compactMap(TimeZone.init(identifier:)))
        VStack(alignment:.leading,spacing:8) {
            Group {
                if let best = band.best {
                    let from = WidgetCalendars(best.start,zone:zone).format(.dateTime.hour().minute())
                    let to = WidgetCalendars(best.end,zone:zone).format(.dateTime.hour().minute())
                    Text(tr("Спільні години","Best time","Общее время")+"  "+from+" – "+to)
                } else {
                    Text(tr("Немає спільних робочих годин","No work hours in common","Рабочие часы не совпадают"))
                }
            }.font(.system(size:11,weight:.medium)).foregroundStyle(.green)
            HStack(spacing:1.5) {
                ForEach(band.cells) { cell in
                    RoundedRectangle(cornerRadius:2).fill(cell.shared ? Color.green.opacity(0.8):Color.primary.opacity(cell.busy == 0 ? 0.08:0.22))
                        .frame(height:15).overlay(alignment:.leading) {
                            if cell.now { Capsule().fill(.primary).frame(width:2,height:21) }
                        }
                }
            }
        }
    }
}
