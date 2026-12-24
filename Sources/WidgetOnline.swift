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
    @Published private(set) var loading = Set<URL>()
    var savingEnergy = false
    private var jobs:[URL:Task<Void,Never>] = [:]

    func use(_ entries:[DockEntry]) {
        let wanted = Set(entries.compactMap(\.publicSource))
        for url in Set(jobs.keys).subtracting(wanted) {
            jobs[url]?.cancel(); jobs[url] = nil
            data[url] = nil; loading.remove(url); error.remove(url)
        }
        for url in wanted where jobs[url] == nil { refresh(url) }
    }
    func refresh(_ url:URL, force: Bool = false) {
        jobs[url]?.cancel()
        jobs[url] = Task { [weak self] in
            var manual = force
            while !Task.isCancelled {
                self?.loading.insert(url)
                do {
                    let result = try await DockPublicData.shared.get(url,force:manual)
                    guard let self,!Task.isCancelled else { return }
                    if data[url] != result { data[url] = result }
                    error.remove(url)
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.error.insert(url)
                }
                manual = false
                self?.loading.remove(url)
                let period:Double = url.host == "github.com" ? 3600:1200
                let slow = self?.savingEnergy == true
                do { try await Task.sleep(for:.seconds(period*(slow ? 2:1)),tolerance:.seconds(slow ? 180:60)) } catch { return }
            }
        }
    }
}

struct DockOnlineFace: View {
    @ObservedObject var data:DockOnline
    let entry:DockEntry
    let size:CGSize
    let widget:DockWidget
    var u:CGFloat { min(size.width,size.height) }
    private var f:Bool { entry.options["fahrenheit"] == "1" }
    var body:some View {
        if let url = entry.publicSource,let result = data.data[url] {
            switch result {
            case .weather(let w): forecast(w)
            case .contributions(let g):
                if entry.options["year"] == "1" {
                    ContributionCells(grid:g,columns:max(6,min(53,Int(size.width/3.5))))
                        .frame(width:size.width*0.92,height:size.height*0.86)
                } else { DockContributionSummary(grid:g,size:size) }
            case .cities: EmptyView()
            }
        } else {
            Image(systemName:entry.glyph).symbolRenderingMode(.multicolor)
                .font(.system(size:u*0.51,weight:.medium))
                .overlay(alignment:.bottomTrailing) {
                    if let url = entry.publicSource,data.error.contains(url) { Image(systemName:"exclamationmark.circle.fill").foregroundStyle(.orange) }
                }
        }
    }
    @ViewBuilder private func forecast(_ w:WidgetForecast) -> some View {
        let now = w.current, days = w.daily
        let icon = WidgetForecast.symbol(now.weather_code,day:now.is_day == 1)
        let temp = w.temperature(now.temperature_2m,fahrenheit:f)
        let layout = size.width > u*1.25 ? AnyLayout(HStackLayout(spacing:5)):AnyLayout(VStackLayout(spacing:1))
        Group {
            switch widget {
            case .wind:
                layout {
                    Image(systemName:"location.north.fill").rotationEffect(.degrees(now.wind_direction_10m))
                    Text(w.wind(mph:entry.options["mph"] == "1"))
                }
            case .sun:
                if days.length > 0 {
                    VStack(alignment:.leading,spacing:4) {
                        Label(String(days.sunrise[0].suffix(5)),systemImage:"sunrise.fill")
                        Label(String(days.sunset[0].suffix(5)),systemImage:"sunset.fill")
                    }
                }
            case .hours,.days:
                let hours = widget == .hours
                let indices = hours ? Array(w.upcoming.prefix(3)):Array(0..<min(3,days.length))
                HStack(spacing:6) {
                    ForEach(indices,id:\.self) { i in
                        VStack(spacing:1) {
                            Text(hours ? String(w.hourly.time[i].suffix(5).prefix(2)):String(days.time[i].suffix(2))).font(.system(size:u*0.17)).opacity(0.78)
                            Image(systemName:WidgetForecast.symbol(hours ? w.hourly.weather_code[i]:days.weather_code[i])).symbolRenderingMode(.multicolor)
                            Text(w.temperature(hours ? w.hourly.temperature_2m[i]:days.temperature_2m_max[i],fahrenheit:f))
                        }
                    }
                }
            default:
                layout {
                    Image(systemName:icon).symbolRenderingMode(.multicolor).font(.system(size:u*0.42))
                    VStack(spacing:1) {
                        if widget == .dateWeather { Text(String(now.time.prefix(10).suffix(5))).font(.system(size:u*0.20)) }
                        else if widget == .city { Text(entry.options["city"] ?? "").font(.system(size:u*0.21)) }
                        Text(temp).font(.system(size:u*(widget == .degrees ? 0.28:0.38),weight:.semibold,design:.rounded))
                        if widget == .forecast,days.length > 0 {
                            Text(w.temperature(days.temperature_2m_min[0],fahrenheit:f)+" / "+w.temperature(days.temperature_2m_max[0],fahrenheit:f)).font(.system(size:u*0.19))
                        }
                    }
                }
            }
        }.lineLimit(1).minimumScaleFactor(0.51).font(.system(size:u*0.24,weight:.medium,design:.rounded)).monospacedDigit()
    }
}

struct DockContributionSummary:View {
    let grid:ContributionGrid
    let size:CGSize
    var body:some View {
        let side = min(size.width,size.height),v = size.height > size.width
        let stats = grid.recent
        let layout = v ? AnyLayout(VStackLayout(alignment:.leading,spacing:2)):AnyLayout(HStackLayout(spacing:7))
        VStack(spacing:side*0.065) {
            if max(size.width,size.height) > side*1.75 {
                layout {
                    detail(stats.today,tr("день","today"))
                    detail(stats.week,tr("тиждень","week"))
                    detail(stats.streak,tr("серія","streak"))
                }
                .font(.system(size:min(11,side*0.221),weight:.semibold,design:.rounded)).monospacedDigit()
                .minimumScaleFactor(0.6).lineLimit(1)
            }
            Canvas { c,s in
                let step = max(4.5,side*0.147)
                let rows = max(1,Int((s.height+0.7)/step)),cols = max(1,Int((s.width+0.7)/step))
                let colors:[Color] = [Color.primary.opacity(0.12),Color(dock:0x78b37d),Color(dock:0x61c17b),
                                      Color(dock:0x4ed677),Color(dock:0x27ef69)]
                let start = grid.days.suffix(rows*cols)
                let offset = rows*cols-start.count
                let left = (s.width-step*CGFloat(cols))*0.5,top = (s.height-step*CGFloat(rows))*0.5
                for (n,day) in start.enumerated() {
                    let i = n+offset
                    let r = CGRect(x:left+CGFloat(i%cols)*step,y:top+CGFloat(i/cols)*step,width:step,height:step)
                    c.fill(Path(ellipseIn:r.insetBy(dx:step*0.105,dy:step*0.105)),with:.color(colors[max(0,min(4,day.level))]))
                }
            }
        }.padding(.horizontal,side*0.135).padding(.vertical,side*0.035)
            .frame(width:size.width,height:size.height)
            .background(Color.white.opacity(0.065),in:RoundedRectangle(cornerRadius:side*0.37))
    }
    private func detail(_ n:Int?,_ name:String) -> some View {
        HStack(spacing:3) {
            Text(n.map(String.init) ?? "–").fontWeight(.heavy)
            Text(name).foregroundStyle(.secondary)
        }
    }
}

struct ContributionCells:View {
    let grid: ContributionGrid
    let columns:Int
    var body:some View {
        Canvas { c,s in
            let list = grid.days
            let rest = (7-list.count%7)%7
            let total = max(1,min(53,columns)), start = max(0,list.count+rest-total*7)
            let offset = list.count+rest < total*7 ? total*7-list.count-rest:0
            let side = min(s.width/CGFloat(total),s.height/7)
            let marks: [UInt32] = [0x465263,0x247056,0x2eab75,0x45dc84,0x9bf7ad]
            for (n,cell) in list.dropFirst(start).enumerated() {
                let idx = n+offset
                let p = CGRect(x:(s.width-side*CGFloat(total))/2+CGFloat(idx/7)*side,
                               y:(s.height-side*7)/2+CGFloat(idx%7)*side,width:side,height:side)
                c.fill(Path(roundedRect:p.insetBy(dx:side*0.095,dy:side*0.095),cornerRadius:side*0.17),
                       with:.color(Color(dock:marks[min(4,max(0,cell.level))])))
            }
        }
    }
}

struct DockOnlinePanel:View {
    @ObservedObject var data: DockOnline
    @ObservedObject var store: DockStore
    let profile: UUID
    let initial: DockEntry
    @State private var search = ""
    @State private var cities:[WeatherPlace] = []
    @State private var finding = false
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
                    Text(tr("Дані не оновились. Перевір адресу або повтори пізніше.","Update failed. Check the address or try again later."))
                        .foregroundStyle(.orange).font(.caption)
                }
                if let result = data.data[url] {
                    switch result {
                    case .contributions(let grid): githubPanel(grid)
                    case .weather(let w): forecast(w)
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
        }.onAppear { search = item.options[github ? "login":"city"] ?? "" }
    }
    private func choose(_ city:WeatherPlace) {
        store.edit(initial.id,profile:profile) { item in
            item.options["city"] = city.name
            item.options["lat"] = String(city.latitude)
            item.options["lon"] = String(city.longitude)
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
            finding = true
            Task {
                defer { finding = false }
                do {
                    cities = try await DockPublicData.shared.cities(input,language:AppLanguage.current.rawValue)
                    if cities.isEmpty { message = tr("Місто не знайдено.","No matching city.") }
                } catch { message = error.localizedDescription }
            }
        }
    }
    @ViewBuilder private func githubPanel(_ g:ContributionGrid) -> some View {
        let login = item.options["login"] ?? ""
        HStack {
            if let url = URL(string:"https://github.com/"+login) { Link("@"+login,destination:url) }
            Spacer()
            if let n = g.total { Text("\(n)").font(.system(size:24,weight:.bold,design:.rounded)) }
        }
        DockContributionSummary(grid:g,size:.init(width:260,height:44))
        ContributionCells(grid:g,columns:53).frame(height:66)
        Toggle(tr("Показувати в Dock увесь рік","Show the full year in the Dock"),isOn:flag("year")).controlSize(.small)
        HStack {
            Text(g.days.first?.date ?? "")
            Spacer()
            Text(g.days.last?.date ?? "")
        }.font(.caption).foregroundStyle(.secondary)
    }
    private func forecast(_ w:WidgetForecast) -> some View {
        let now = w.current,days = w.daily
        return VStack(alignment:.leading,spacing:10) {
            HStack(spacing:12) {
                Image(systemName:WidgetForecast.symbol(now.weather_code,day:now.is_day == 1)).symbolRenderingMode(.multicolor).font(.system(size:37))
                VStack(alignment:.leading,spacing:3) {
                    Text(item.options["city"] ?? "").font(.headline)
                    Text(w.wind(mph:item.options["mph"] == "1")+"   ·   "+String(Int(min(100,max(0,now.relative_humidity_2m))))+"%")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(w.temperature(now.temperature_2m,fahrenheit:fahrenheit)).font(.system(size:38,weight:.medium,design:.rounded))
            }
            ScrollView(.horizontal) {
                HStack(spacing:5) {
                    ForEach(w.upcoming,id:\.self) { i in
                        VStack(spacing:4) {
                            Text(String(w.hourly.time[i].suffix(5))).font(.caption2).foregroundStyle(.secondary)
                            Image(systemName:WidgetForecast.symbol(w.hourly.weather_code[i])).symbolRenderingMode(.multicolor)
                            Text(w.temperature(w.hourly.temperature_2m[i],fahrenheit:fahrenheit)).font(.callout).monospacedDigit()
                        }.frame(width:48,height:71).background(.white.opacity(0.075),in:RoundedRectangle(cornerRadius:11))
                    }
                }
            }.scrollIndicators(.hidden).frame(height:74)
            ScrollView {
                ForEach(0..<days.length,id:\.self) { i in
                    HStack {
                        Text(String(days.time[i].suffix(5))).monospacedDigit()
                        Spacer()
                        Image(systemName:WidgetForecast.symbol(days.weather_code[i])).symbolRenderingMode(.multicolor)
                        Spacer()
                        Text(w.temperature(days.temperature_2m_min[i],fahrenheit:fahrenheit)).opacity(0.68)
                        Text(w.temperature(days.temperature_2m_max[i],fahrenheit:fahrenheit)).fontWeight(.medium)
                    }.padding(.vertical,4)
                }
            }
            if days.length > 0 {
                HStack {
                    Label(String(days.sunrise[0].suffix(5)),systemImage:"sunrise.fill")
                    Spacer()
                    Label(String(days.sunset[0].suffix(5)),systemImage:"sunset.fill")
                }.foregroundStyle(Color(dock:0xffc264))
            }
        }
    }
}
