import SwiftUI
import AppKit

extension DockEntry {
    var publicSource: URL? {
        guard let w = widget else { return nil }
        if w == .github { return ContributionGrid.url(options["login"] ?? "") }
        guard w.group == .weather,let lat = options["lat"].flatMap(Double.init),let lon = options["lon"].flatMap(Double.init) else { return nil }
        return WidgetForecast.url(lat,lon)
    }
}

@MainActor
final class DockOnline: ObservableObject {
    @Published private(set) var data:[URL:DockPublicData.Value] = [:]
    @Published private(set) var error = Set<URL>()
    @Published private(set) var failure:[URL:DockPublicData.Failure] = [:]
    @Published private(set) var updated:[URL:Date] = [:]
    @Published private(set) var loading = Set<URL>()
    var savingEnergy = false
    private let source:DockPublicData?
    private var jobs:[URL:Task<Void,Never>] = [:]
    private var visible = Set<URL>()
    private var readers:[UUID:URL] = [:]
    init(source:DockPublicData? = .shared) { self.source = source }

    #if NOTCHLY_TEST_FIXTURES
    func preview(_ grid:ContributionGrid,for entry:DockEntry) {
        guard let url = entry.publicSource else { preconditionFailure("Missing fixture source") }
        data[url] = .contributions(grid)
    }
    #endif

    func use(_ entries:[DockEntry]) {
        visible = Set(entries.compactMap(\.publicSource))
        sync()
    }
    func panel(_ id:UUID,source:URL?) {
        readers[id] = source
        sync()
    }
    func cities(_ name:String,language:String) async throws -> [WeatherPlace] {
        try await source?.cities(name,language:language) ?? []
    }
    private func sync() {
        let wanted = visible.union(readers.values)
        for url in Set(jobs.keys).subtracting(wanted) {
            jobs[url]?.cancel();jobs[url] = nil
            data[url] = nil;loading.remove(url);error.remove(url)
            failure[url] = nil;updated[url] = nil
        }
        for url in wanted where jobs[url] == nil { refresh(url) }
    }
    func refresh(_ url:URL,force:Bool = false) {
        guard let source,visible.contains(url) || readers.values.contains(url) else { return }
        jobs[url]?.cancel()
        jobs[url] = Task { [weak self] in
            var manual = force,misses = 0
            if let (stamp,last) = await source.cached(url),!Task.isCancelled,self?.data[url] == nil {
                self?.updated[url] = stamp
                self?.data[url] = last
            }
            while !Task.isCancelled {
                self?.loading.insert(url)
                do {
                    let result = try await source.get(url,force:manual)
                    let stored = await source.cached(url)?.0
                    guard let self,!Task.isCancelled else { return }
                    if data[url] != result { data[url] = result }
                    updated[url] = stored ?? .now
                    failure[url] = nil
                    error.remove(url)
                    misses = 0
                } catch {
                    guard !Task.isCancelled else { return }
                    misses += 1
                    self?.error.insert(url)
                    self?.failure[url] = error as? DockPublicData.Failure ?? .unavailable
                }
                manual = false
                self?.loading.remove(url)
                // At login and after sleep the network comes a few seconds later than the Dock.
                let soon = misses > 0 && self?.failure[url] == .unavailable
                let slow = !soon && self?.savingEnergy == true
                let period:Double = soon ? min(1200,10*pow(2,Double(misses-1))):url.host == "github.com" ? 3600:1200
                do { try await Task.sleep(for:.seconds(period*(slow ? 2:1)),tolerance:.seconds(soon ? 2:slow ? 180:60)) } catch { return }
            }
        }
    }
    deinit { jobs.values.forEach { $0.cancel() } }
}

struct DockOnlineFace: View {
    @ObservedObject var data:DockOnline
    let entry:DockEntry
    let size:CGSize
    let widget:DockWidget
    var theme:DockTheme = .glass
    @Environment(\.colorScheme) private var scheme
    var u:CGFloat { min(size.width,size.height) }
    /// White clouds and snow need a dark tile.
    private var paint:SymbolRenderingMode { scheme == .light ? .hierarchical:.multicolor }
    private var f:Bool { entry.options["fahrenheit"] == "1" }
    var body:some View {
        if let url = entry.publicSource,let result = data.data[url] {
            switch result {
            case .weather(let w): TimelineView(.everyMinute) { moment in
                // Old values fade, so nobody takes them for the weather of now.
                forecast(w,at:moment.date).opacity(moment.date.timeIntervalSince(w.observed) > 7200 ? 0.45:1)
            }
            case .contributions(let g):
                if entry.options["year"] == "1" {
                    ContributionCells(grid:g,columns:max(6,min(53,Int(size.width/3.5))),theme:theme)
                        .frame(width:size.width*0.92,height:size.height*0.86)
                } else { DockContributionSummary(grid:g,size:size,theme:theme) }
            case .cities: EmptyView()
            }
        } else {
            Image(systemName:entry.glyph).symbolRenderingMode(paint)
                .font(.system(size:u*0.51,weight:.medium))
                .overlay(alignment:.bottomTrailing) {
                    if let url = entry.publicSource,data.error.contains(url) { Image(systemName:"exclamationmark.circle.fill").foregroundStyle(.orange) }
                }
        }
    }
    @ViewBuilder private func forecast(_ w:WidgetForecast,at date:Date) -> some View {
        let today = w.nextDays(at:date)
        let temp = w.temperature(w.current.temperature_2m,fahrenheit:f)
        let layout = size.width > u*1.25 ? AnyLayout(HStackLayout(spacing:5)):AnyLayout(VStackLayout(spacing:1))
        Group {
            switch widget {
            case .wind:
                layout {
                    if let angle = w.direction {
                        // The number says where the wind comes from, and the arrow shows where it goes.
                        Image(systemName:"location.north.fill").rotationEffect(.degrees(angle+180))
                    } else { Image(systemName:"wind") }
                    Text(w.wind(mph:entry.options["mph"] == "1"))
                }
            case .sun:
                if let sun = w.nextSun(at:date) {
                    layout {
                        Image(systemName:sun.symbol).foregroundStyle(Color(dock:0xffbc68)).font(.system(size:u*0.42))
                        VStack(alignment:.leading,spacing:1) {
                            Text(w.local(sun.date,.dateTime.hour().minute())).fontWeight(.semibold)
                            Text(w.timeLeft(sun,at:date)).font(.system(size:u*0.2)).opacity(0.8)
                        }
                    }
                } else { Label("–",systemImage:"sun.max") }
            case .hours,.days:
                let hours = widget == .hours
                let indices = Array((hours ? w.nextHours(at:date):today).prefix(3))
                let columns = size.height > u*1.25 ? AnyLayout(VStackLayout(spacing:u*0.08)):AnyLayout(HStackLayout(spacing:6))
                columns {
                    ForEach(indices,id:\.self) { i in
                        VStack(spacing:1) {
                            Text(hours ? w.local(w.hour(i),.dateTime.hour(.twoDigits(amPM:.omitted))):w.local(w.day(i),.dateTime.weekday(.abbreviated)))
                                .font(.system(size:u*0.17)).opacity(0.78)
                            Image(systemName:hours ? w.hourlySymbol(i):w.dailySymbol(i)).symbolRenderingMode(paint).frame(height:u*0.3)
                            Text(w.temperature(hours ? w.hourlyValue(i):w.high(i),fahrenheit:f))
                        }
                    }
                    if indices.isEmpty { Text("–") }
                }
            case .forecast:
                layout {
                    VStack(spacing:1) {
                        Image(systemName:w.symbol).symbolRenderingMode(paint).font(.system(size:u*0.4))
                        if let day = today.first,let rain = WidgetForecast.percent(w.rain(day)) {
                            Text(rain).font(.system(size:u*0.19,weight:.bold))
                        }
                    }
                    if let day = today.first {
                        VStack(alignment:size.height > u*1.25 ? .center:.trailing,spacing:0) {
                            Text(w.temperature(w.high(day),fahrenheit:f)).font(.system(size:u*0.36,weight:.semibold))
                            Text(w.temperature(w.low(day),fahrenheit:f)).opacity(0.7)
                        }
                    } else { Text(temp) }
                }
            default:
                layout {
                    Image(systemName:w.symbol).symbolRenderingMode(paint).font(.system(size:u*0.4))
                    VStack(spacing:1) {
                        if widget == .dateWeather { Text(w.local(date,.dateTime.day().month(.abbreviated))).font(.system(size:u*0.20)) }
                        else if widget == .city {
                            Text(entry.options["city"] ?? "").font(.system(size:u*0.21))
                            Text(w.local(date,.dateTime.hour().minute())).font(.system(size:u*0.18)).opacity(0.8)
                        }
                        Text(temp).font(.system(size:u*(widget == .degrees || widget == .city ? 0.28:0.38),weight:.semibold,design:.rounded))
                    }
                }
            }
        }.lineLimit(1).minimumScaleFactor(0.51).font(.system(size:u*0.24,weight:.medium,design:.rounded)).monospacedDigit()
    }
}

/// Use the same intensity scale in the compact graph, yearly graph and panel.
/// A paper tile can sit on a dark popup, so contrast follows the view's scheme.
private func contributionColors(_ theme:DockTheme,scheme:ColorScheme) -> [Color] {
    let accent: Color
    if scheme == .light {
        accent = theme.paper || theme == .stereo ? Color(dock:0x9b4207):Color(dock:0x006439)
    } else {
        accent = theme.accentRGB == 0xffffff ? Color(dock:0x47ef89):theme.accent
    }
    return [Color.primary.opacity(0.13),accent.opacity(0.37),accent.opacity(0.58),accent.opacity(0.79),accent]
}

struct DockContributionSummary:View {
    let grid:ContributionGrid
    let size:CGSize
    var theme:DockTheme = .glass
    @Environment(\.colorScheme) private var scheme
    var body:some View {
        let side = min(size.width,size.height),v = size.height > size.width
        let stats = grid.recent
        let colors = contributionColors(theme,scheme:scheme)
        let layout = v ? AnyLayout(VStackLayout(alignment:.leading,spacing:2)):AnyLayout(HStackLayout(spacing:4))
        VStack(spacing:side*0.065) {
            if max(size.width,size.height) > side*1.75 {
                layout {
                    detail(stats.today,tr("день","today"),symbol:"sun.max.fill")
                    detail(stats.week,tr("тиждень","week"),symbol:"calendar")
                    detail(stats.streak,tr("серія","streak"),symbol:"flame.fill")
                }
                .font(.system(size:min(11,side*0.221),weight:.semibold,design:.rounded)).monospacedDigit()
                .minimumScaleFactor(0.6).lineLimit(1)
            }
            Canvas { c,s in
                // Four rows always fit below the numbers, so neither of them touches an edge.
                let step = max(4.5,min(side*0.147,(s.height+0.7)/4))
                let rows = max(1,Int((s.height+0.7)/step)),cols = max(1,Int((s.width+0.7)/step))
                let start = grid.days.suffix(rows*cols)
                let offset = rows*cols-start.count
                let left = (s.width-step*CGFloat(cols))*0.5,top = (s.height-step*CGFloat(rows))*0.5
                for (n,day) in start.enumerated() {
                    let i = n+offset
                    let r = CGRect(x:left+CGFloat(i%cols)*step,y:top+CGFloat(i/cols)*step,width:step,height:step)
                    let cell = r.insetBy(dx:step*0.105,dy:step*0.105)
                    c.fill(theme.pixel ? Path(cell):Path(ellipseIn:cell),with:.color(colors[max(0,min(4,day.level))]))
                }
            }
        }.padding(.horizontal,side*0.135).padding(.vertical,side*0.08)
            .frame(width:size.width,height:size.height)
    }
    private func detail(_ n:Int?,_ name:String,symbol:String) -> some View {
        let count = n.map(String.init) ?? "–"
        return HStack(spacing:2) {
            Text(count).fontWeight(.heavy).fixedSize()
            ViewThatFits(in:.horizontal) {
                Text(name).fixedSize()
                Image(systemName:symbol).imageScale(.small)
            }.foregroundStyle(.secondary)
        }.accessibilityElement(children:.ignore).accessibilityLabel(name).accessibilityValue(count)
    }
}

struct ContributionCells:View {
    let grid: ContributionGrid
    let columns:Int
    var theme:DockTheme = .glass
    @Environment(\.colorScheme) private var scheme
    var body:some View {
        let colors = contributionColors(theme,scheme:scheme)
        Canvas { c,s in
            let list = grid.days
            let rest = (7-list.count%7)%7
            let total = max(1,min(53,columns)), start = max(0,list.count+rest-total*7)
            let offset = list.count+rest < total*7 ? total*7-list.count-rest:0
            let side = min(s.width/CGFloat(total),s.height/7)
            for (n,cell) in list.dropFirst(start).enumerated() {
                let idx = n+offset
                let p = CGRect(x:(s.width-side*CGFloat(total))/2+CGFloat(idx/7)*side,
                               y:(s.height-side*7)/2+CGFloat(idx%7)*side,width:side,height:side)
                c.fill(Path(roundedRect:p.insetBy(dx:side*0.095,dy:side*0.095),cornerRadius:theme.pixel ? 0:side*0.17),
                       with:.color(colors[min(4,max(0,cell.level))]))
            }
        }
    }
}

struct DockOnlinePanel:View {
    @Environment(\.dockPopupTheme) private var popupTheme
    @ObservedObject var data: DockOnline
    @ObservedObject var store: DockStore
    let profile: UUID
    let initial: DockEntry
    @State private var search = ""
    @State private var cities:[WeatherPlace] = []
    @State private var finding = false
    @State private var searchJob:Task<Void,Never>?
    @State private var token = UUID()
    @State private var message:String?
    private var item:DockEntry { store.options.profiles.first { $0.id == profile }?.items.first { $0.id == initial.id } ?? initial }
    private var github:Bool { item.widget == .github }
    private var fahrenheit: Bool { item.options["fahrenheit"] == "1" }
    private func flag(_ key:String) -> Binding<Bool> {
        Binding(get:{ item.options[key] == "1" },set:{ value in store.edit(initial.id,profile:profile) { $0.options[key] = value ? "1":"0" } })
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                TextField(github ? "GitHub username":tr("Знайти місто","Find a city"),text:$search)
                    .textFieldStyle(.roundedBorder).onSubmit { submit() }
                Button { submit() } label: { Image(systemName:github ? "arrow.right":"magnifyingglass") }
                    .disabled(finding || search.isEmpty)
                if let source = item.publicSource {
                    Button { data.refresh(source,force:true) } label: { Image(systemName:"arrow.clockwise") }
                        .disabled(data.loading.contains(source))
                }
            }
            if finding { ProgressView().controlSize(.small) }
            if let message { Text(message).foregroundStyle(.orange).font(.caption) }
            if !cities.isEmpty {
                ScrollView {
                    ForEach(cities) { city in DockAction(title:city.label,symbol:"mappin") { choose(city) } }
                }
            } else if let url = item.publicSource {
                if data.error.contains(url) {
                    HStack {
                        Text(failureMessage(url))
                        if let stamp = data.updated[url] {
                            Spacer(minLength:3)
                            Label(stamp.formatted(date:.abbreviated,time:.shortened),systemImage:"clock.arrow.circlepath")
                        }
                    }.foregroundStyle(.orange).font(.caption)
                }
                if let result = data.data[url] {
                    switch result {
                    case .contributions(let grid): githubPanel(grid)
                    case .weather(let w): TimelineView(.everyMinute) { WeatherDetails(w:w,item:item,date:$0.date) }
                    case .cities: EmptyView()
                    }
                } else if data.loading.contains(url) { ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity) }
            } else {
                Text(github ? tr("Укажи публічний профіль для календаря внесків. Токен не потрібен.",
                                "Enter a public profile to see the contribution calendar. No token needed."):
                    tr("Вибери місто для прогнозу. До Open-Meteo надсилаються пошук і координати вибраного міста, не твоє місцеперебування.",
                       "Choose a city. Open-Meteo receives the search and selected city coordinates, without using your Mac’s location."))
                    .foregroundStyle(.secondary).font(.callout).frame(maxHeight:.infinity)
            }
            if !github {
                HStack {
                    Toggle("°F",isOn:flag("fahrenheit"))
                    Toggle("mph",isOn:flag("mph"))
                    Spacer()
                    Link("Open-Meteo ↗",destination:URL(string:"https://open-meteo.com/")!).font(.caption)
                }.controlSize(.small)
            }
        }.onAppear {
            search = item.options[github ? "login":"city"] ?? ""
            data.panel(token,source:item.publicSource)
        }.onChange(of:item.publicSource) { _,url in data.panel(token,source:url) }
        .onChange(of:search) { _,_ in
            searchJob?.cancel();searchJob = nil;finding = false
            message = nil
            cities.removeAll()
        }
        .onDisappear {
            searchJob?.cancel()
            data.panel(token,source:nil)
        }
    }
    private func choose(_ city:WeatherPlace) {
        store.edit(initial.id,profile:profile) { item in
            item.options["city"] = city.name
            item.options["lat"] = String(city.rounded.lat)
            item.options["lon"] = String(city.rounded.lon)
        }
        cities.removeAll(); search = city.name
    }
    private func submit() {
        guard !finding else { return }
        let input = search.trimmingCharacters(in:.whitespacesAndNewlines)
        message = nil
        if github {
            guard ContributionGrid.url(input) != nil else { message = tr("Перевір ім’я користувача.","Check the username."); return }
            store.edit(item.id,profile:profile) { $0.options["login"] = input }
        } else {
            guard !input.isEmpty else { return }
            finding = true
            searchJob?.cancel()
            searchJob = Task {
                defer { if !Task.isCancelled { finding = false } }
                do {
                    let choices = try await data.cities(input,language:AppLanguage.current.rawValue)
                    guard !Task.isCancelled else { return }
                    cities = choices.filter { WidgetForecast.url($0.latitude,$0.longitude) != nil }
                    if cities.isEmpty { message = tr("Місто не знайдено.","No matching city.") }
                } catch {
                    guard !Task.isCancelled else { return }
                    message = error is DockPublicData.Failure ? tr("Пошук не відповідає. Спробуй пізніше.","The search doesn’t answer. Try again later.","Поиск не отвечает. Попробуй позже."):error.localizedDescription
                }
            }
        }
    }
    @ViewBuilder private func githubPanel(_ g:ContributionGrid) -> some View {
        let login = item.options["login"] ?? ""
        let theme = popupTheme ?? store.options.profiles.first { $0.id == profile }?.theme ?? store.options.active.theme
        HStack {
            if let url = URL(string:"https://github.com/"+login) { Link("@"+login,destination:url) }
            Spacer()
            if let n = g.total { Text("\(n)").font(.system(size:24,weight:.bold,design:.rounded)) }
        }
        DockContributionSummary(grid:g,size:.init(width:260,height:44),theme:theme)
        ContributionCells(grid:g,columns:53,theme:theme).frame(height:66)
        Toggle(tr("Показувати в Dock увесь рік","Show the full year in the Dock"),isOn:flag("year")).controlSize(.small)
        HStack {
            Text(g.days.first?.date ?? "")
            Spacer()
            Text(g.days.last?.date ?? "")
        }.font(.caption).foregroundStyle(.secondary)
    }
    private func failureMessage(_ url:URL) -> String {
        switch data.failure[url] {
        case .rateLimit:tr("Ліміт запитів. Спробуй пізніше.","Request limit reached. Try again later.","Лимит запросов. Повтори позже.")
        case .notFound:tr("Профіль не знайдено.","Profile not found.","Профиль не найден.")
        default:tr("Дані не оновились. Перевір адресу або повтори пізніше.","Update failed. Check the address or try again later.")
        }
    }
}
