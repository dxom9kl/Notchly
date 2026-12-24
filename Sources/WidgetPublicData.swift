import Foundation

struct WeatherPlace: Decodable, Equatable, Identifiable, Sendable {
    var id: Int
    var name: String
    var country: String?
    var latitude, longitude: Double
    var label: String { [name,country].compactMap { $0 }.joined(separator:", ") }
    struct Results: Decodable { let results:[WeatherPlace]? }
}

struct WidgetForecast: Decodable, Equatable, Sendable {
    struct Current: Decodable, Equatable, Sendable {
        let time: String
        let temperature_2m, apparent_temperature, wind_speed_10m, wind_direction_10m, relative_humidity_2m: Double
        let weather_code, is_day: Int
    }
    struct Days: Decodable, Equatable, Sendable {
        let time,sunrise,sunset:[String]
        let temperature_2m_min,temperature_2m_max:[Double]
        let weather_code:[Int]
        var length:Int { [time.count,sunrise.count,sunset.count,temperature_2m_max.count,temperature_2m_min.count,weather_code.count].min() ?? 0 }
    }
    struct Hours: Decodable,Equatable, Sendable {
        let time:[String]
        let temperature_2m:[Double]
        let weather_code:[Int]
        var length:Int { min(time.count,temperature_2m.count,weather_code.count) }
    }
    let current:Current
    let daily: Days
    let hourly: Hours
    var upcoming:[Int] {
        let first = String(current.time.prefix(13))
        return Array(hourly.time.prefix(hourly.length).indices.filter { hourly.time[$0] >= first }.prefix(12))
    }
    func temperature(_ c:Double,fahrenheit:Bool) -> String {
        let value = fahrenheit ? c*1.8+32:c
        return "\(Int(min(999,max(-999,value)).rounded()))°"
    }
    func wind(mph:Bool) -> String {
        let speed = current.wind_speed_10m*(mph ? 0.621371:1)
        return "\(Int(min(9999,max(0,speed)).rounded())) "+(mph ? "mph":"km/h")
    }
    static func symbol(_ code:Int,day:Bool = true) -> String {
        switch code {
        case 0: day ? "sun.max.fill":"moon.stars.fill"
        case 1,2: day ? "cloud.sun.fill":"cloud.moon.fill"
        case 3: "cloud.fill"
        case 45,48: "cloud.fog.fill"
        case 51...57: "cloud.drizzle.fill"
        case 61...67,80...82:"cloud.rain.fill"
        case 71...77,85,86:"cloud.snow.fill"
        case 95...99:"cloud.bolt.rain.fill"
        default: "cloud.fill"
        }
    }
    static func url(_ lat:Double,_ lon:Double) -> URL? {
        guard (-90...90).contains(lat),(-180...180).contains(lon) else { return nil }
        let query = [
            ("latitude",String(lat)),("longitude",String(lon)),("timezone","auto"),("forecast_days","7"),
            ("current","temperature_2m,apparent_temperature,weather_code,wind_speed_10m,wind_direction_10m,relative_humidity_2m,is_day"),
            ("daily","temperature_2m_min,temperature_2m_max,weather_code,sunrise,sunset"),
            ("hourly","temperature_2m,weather_code")
        ]
        var url = URLComponents(string:"https://api.open-meteo.com/v1/forecast")
        url?.queryItems = query.map { URLQueryItem(name:$0.0,value:$0.1) }
        return url?.url
    }
}

struct ContributionGrid: Equatable, Sendable {
    struct Cell: Equatable,Sendable {
        var date: String
        var level: Int
        var count: Int?
    }
    let days:[Cell]
    var total: Int? { days.allSatisfy({ $0.count != nil }) ? days.compactMap(\.count).reduce(0,+):nil }
    struct Recent:Equatable,Sendable {
        let today:Int?, week:Int?, streak:Int
    }
    /// A missing count is different from a day with no contributions. Align
    /// counters with the last date that GitHub actually returned.
    var recent:Recent {
        let last = days.last
        let week = days.suffix(7)
        let total = week.count == 7 && week.allSatisfy { $0.count != nil } ? week.compactMap(\.count).reduce(0,+):nil
        let reversed = days.reversed().dropFirst(last?.level == 0 ? 1:0)
        return Recent(today:last?.count,week:total,streak:reversed.prefix { $0.level > 0 }.count)
    }
    // Public profile markup is not an API contract. Treat unknown layouts as
    // unavailable, never as a year of zero contributions.
    static func parse(_ data:Data) -> Self? {
        guard data.count < 3_000_000,let page = String(data:data,encoding:.utf8) else { return nil }
        func field(_ key:String,in text:String) -> String? {
            guard let range = text.range(of:key+"=\""),let end = text[range.upperBound...].firstIndex(of:"\"") else { return nil }
            return String(text[range.upperBound..<end])
        }
        var counts = [String:Int]()
        for sub in page.components(separatedBy:"<tool-tip").dropFirst().prefix(500) {
            guard let raw = sub.split(separator:"<").first else { continue }
            let text = String(raw.prefix(800))
            guard let id = field("for",in:text),let inner = text.split(separator:">").last else { continue }
            let token = inner.trimmingCharacters(in:.whitespacesAndNewlines).prefix(while:{ $0 != " " })
            if token == "No" { counts[id] = 0 }
            else if let n = Int(token.replacingOccurrences(of:",",with:"")), (0...10_000_000).contains(n) { counts[id] = n }
        }
        var days = [String:Cell]()
        for piece in page.components(separatedBy:"<td").dropFirst().prefix(500) {
            let tag = String(piece.prefix(while:{ $0 != ">" }).prefix(750))
            guard let date = field("data-date",in:tag),date.count == 10,
                  date.range(of:#"^\d{4}-\d{2}-\d{2}$"#,options:.regularExpression) != nil,
                  let level = field("data-level",in:tag).flatMap(Int.init),(0...4).contains(level) else { continue }
            days[date] = Cell(date:date,level:level,count:field("id",in:tag).flatMap { counts[$0] })
        }
        guard !days.isEmpty else { return nil }
        return .init(days:days.values.sorted { $0.date < $1.date })
    }
    static func url(_ name:String) -> URL? {
        guard name.count <= 39,name.range(of:#"^[a-zA-Z0-9]+(?:-[a-zA-Z0-9]+)*$"#,options:.regularExpression) != nil else { return nil }
        return URL(string:"https://github.com/users/\(name)/contributions")
    }
}

actor DockPublicData {
    static let shared = DockPublicData()
    enum Failure: Error { case unavailable, unknown }
    enum Value: Equatable,Sendable { case weather(WidgetForecast), contributions(ContributionGrid), cities([WeatherPlace]) }
    private let session:URLSession
    private var saved:[URL:(Date,Value)] = [:]
    private var pending:[URL: Task<Value,Error>] = [:]
    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 22
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpAdditionalHeaders = ["Accept-Language":"en-US","User-Agent":"Notchly/2.0 (desktop widget)"]
        session = URLSession(configuration:config)
    }
    func cities(_ text:String,language:String) async throws -> [WeatherPlace] {
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return [] }
        var url = URLComponents(string:"https://geocoding-api.open-meteo.com/v1/search")
        url?.queryItems = [URLQueryItem(name:"name",value:String(text.prefix(80))),.init(name:"count",value:"6"),.init(name:"language",value:language)]
        guard let url = url?.url,case .cities(let cities) = try await get(url) else { return [] }
        return cities
    }
    func get(_ url:URL,force:Bool = false) async throws -> Value {
        let allowed = ["github.com","geocoding-api.open-meteo.com","api.open-meteo.com"]
        guard url.scheme == "https",let host = url.host,allowed.contains(host) else { throw Failure.unknown }
        if let (stamp,value) = saved[url],!force && -stamp.timeIntervalSinceNow < (host == "github.com" ? 3600:1200) { return value }
        if let task = pending[url] { return try await task.value }
        let task = Task { [session] () throws -> Value in
            let (data,reply) = try await session.data(from:url)
            guard (reply as? HTTPURLResponse)?.statusCode == 200,data.count < 3_000_000,reply.url?.host == host else { throw Failure.unavailable }
            if host == "github.com" {
                guard let parsed = ContributionGrid.parse(data) else { throw Failure.unknown }
                return .contributions(parsed)
            }
            if host.hasPrefix("geocoding") { return .cities(try JSONDecoder().decode(WeatherPlace.Results.self,from:data).results ?? []) }
            return .weather(try JSONDecoder().decode(WidgetForecast.self,from:data))
        }
        pending[url] = task
        defer { pending[url] = nil }
        let value = try await task.value
        if saved.count >= 48,let oldest = saved.min(by:{ $0.value.0 < $1.value.0 })?.key { saved.removeValue(forKey:oldest) }
        saved[url] = (Date(),value)
        return value
    }
}
