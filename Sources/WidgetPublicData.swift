import Foundation

struct WeatherPlace: Decodable, Equatable, Identifiable, Sendable {
    var id: Int
    var name: String
    var country: String?
    /// The region tells two towns of the same name apart.
    var admin1: String?
    var latitude, longitude: Double
    var rounded:(lat:Double,lon:Double) { ((latitude*100).rounded()/100,(longitude*100).rounded()/100) }
    var label: String { [name,admin1 == name ? nil:admin1,country].compactMap { $0 }.joined(separator:", ") }
    struct Results: Decodable { let results:[WeatherPlace]? }
}

struct WidgetForecast: Decodable, Equatable, Sendable {
    struct Current:Decodable,Equatable,Sendable {
        let time:Double
        var temperature_2m,apparent_temperature,wind_speed_10m,wind_direction_10m,relative_humidity_2m:Double?
        var weather_code,is_day:Int?
        var wind_gusts_10m:Double?
    }
    struct Days:Decodable,Equatable,Sendable {
        let time:[Double]
        var sunrise,sunset:[Double?]?
        var temperature_2m_min,temperature_2m_max:[Double?]?
        var weather_code:[Int?]?
        var precipitation_probability_max:[Double?]?
        var length:Int { min(8,time.count) }
    }
    struct Hours:Decodable,Equatable,Sendable {
        let time:[Double]
        var temperature_2m:[Double?]?
        var weather_code,is_day:[Int?]?
        var length:Int { min(216,time.count) }
    }
    struct Sun:Equatable,Sendable {
        let rising:Bool
        let date:Date
        var symbol:String { rising ? "sunrise.fill":"sunset.fill" }
    }
    let current:Current
    let daily:Days
    let hourly:Hours
    var timezone:String?
    var utc_offset_seconds:Int?
    var zone:TimeZone {
        if let name = timezone,let local = TimeZone(identifier:name) { return local }
        return TimeZone(secondsFromGMT:max(-43200,min(50400,utc_offset_seconds ?? 0))) ?? .gmt
    }
    var observed:Date { Date(timeIntervalSince1970:current.time) }
    var valid:Bool {
        Self.date(current.time) != nil && hourly.time.count <= 216 && daily.time.count <= 8 &&
            daily.time.allSatisfy { Self.date($0) != nil } && hourly.time.allSatisfy { Self.date($0) != nil }
    }
    private static func date(_ unix:Double?) -> Date? {
        guard let unix,(978307200...7258118400).contains(unix) else { return nil }
        return Date(timeIntervalSince1970:unix)
    }
    private func value<T>(_ array:[T?]?,_ index:Int) -> T? {
        guard let array,array.indices.contains(index) else { return nil }
        return array[index]
    }
    func nextHours(at date:Date) -> [Int] {
        let t = date.timeIntervalSince1970
        return Array(hourly.time.prefix(hourly.length).indices.filter { hourly.time[$0]+3600 > t }.prefix(24))
    }
    func day(_ i:Int) -> Date {
        // The API maintains a fixed offset for daily boundaries. Local noon
        // still falls on the intended date across a DST transition.
        Date(timeIntervalSince1970:daily.time[i]+43200)
    }
    func hour(_ i:Int) -> Date { Date(timeIntervalSince1970:hourly.time[i]) }
    func nextDays(at date:Date) -> [Int] {
        var c = Calendar(identifier:.gregorian)
        c.timeZone = zone
        let start = c.startOfDay(for:date)
        return daily.time.prefix(daily.length).indices.filter { day($0) >= start }
    }
    func sun(_ i:Int,rising:Bool) -> Sun? {
        guard daily.time.indices.contains(i),let time = value(rising ? daily.sunrise:daily.sunset,i),
              let date = Self.date(time),abs(time-daily.time[i]-43200) <= 14*3600 else { return nil }
        return .init(rising:rising,date:date)
    }
    func nextSun(at date:Date) -> Sun? {
        nextDays(at:date).flatMap { i in [sun(i,rising:true),sun(i,rising:false)].compactMap { $0 } }
            .filter { $0.date > date }.min { $0.date < $1.date }
    }
    func high(_ i:Int) -> Double? { value(daily.temperature_2m_max,i) }
    func low(_ i:Int) -> Double? { value(daily.temperature_2m_min,i) }
    func rain(_ i:Int) -> Double? { value(daily.precipitation_probability_max,i) }
    func hourlyValue(_ i:Int) -> Double? { value(hourly.temperature_2m,i) }
    func dailySymbol(_ i:Int) -> String { Self.symbol(value(daily.weather_code,i)) }
    func hourlySymbol(_ i:Int) -> String { Self.symbol(value(hourly.weather_code,i),day:value(hourly.is_day,i) != 0) }
    var symbol:String { Self.symbol(current.weather_code,day:current.is_day != 0) }
    func temperature(_ c:Double?,fahrenheit:Bool) -> String {
        guard let c,c.isFinite else { return "–" }
        let value = fahrenheit ? c*1.8+32:c
        return "\(Int(min(999,max(-999,value)).rounded()))°"
    }
    func wind(mph:Bool,gusts:Bool = false) -> String {
        guard let kmh = gusts ? current.wind_gusts_10m:current.wind_speed_10m,kmh.isFinite,kmh >= 0 else { return "–" }
        let speed = kmh*(mph ? 0.621371:1)
        return "\(Int(min(9999,speed).rounded())) "+(mph ? "mph":"km/h")
    }
    var direction:Double? {
        guard let angle = current.wind_direction_10m,angle.isFinite,(current.wind_speed_10m ?? 0) > 0 else { return nil }
        return (angle.truncatingRemainder(dividingBy:360)+360).truncatingRemainder(dividingBy:360)
    }
    static func percent(_ n:Double?) -> String? {
        guard let n,n.isFinite,(0...100).contains(n) else { return nil }
        return String(Int(n.rounded()))+"%"
    }
    static func symbol(_ raw:Int?,day:Bool = true) -> String {
        guard let code = raw else { return "minus" }
        return switch code {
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
            ("latitude",String((lat*100).rounded()/100)),("longitude",String((lon*100).rounded()/100)),
            ("timezone","auto"),("timeformat","unixtime"),("forecast_days","7"),
            ("current","temperature_2m,apparent_temperature,weather_code,wind_speed_10m,wind_direction_10m,wind_gusts_10m,relative_humidity_2m,is_day"),
            ("daily","temperature_2m_min,temperature_2m_max,weather_code,sunrise,sunset,precipitation_probability_max"),
            ("hourly","temperature_2m,weather_code,is_day")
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
    enum Failure:Error,Equatable { case unavailable,unknown,notFound,rateLimit }
    struct Reply:Sendable {
        static let limit = 3_000_000
        var status:Int
        var data:Data
    }
    typealias Fetch = @Sendable (URL) async throws -> Reply
    // Keep one session for connection reuse. Access requests only on its
    // serial delegate queue, including registration before resume.
    private final class Loader:NSObject,URLSessionDataDelegate,@unchecked Sendable {
        private struct Request {
            let continuation:CheckedContinuation<Reply,Error>
            var data = Data()
        }
        private var requests = [Int:Request]()

        func load(_ url:URL,session:URLSession) async throws -> Reply {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { reply in
                session.delegateQueue.addOperation { [self] in
                    let task = session.dataTask(with:url)
                    requests[task.taskIdentifier] = Request(continuation:reply)
                    task.resume()
                }
            }
        }

        func urlSession(_ session:URLSession,dataTask:URLSessionDataTask,didReceive response:URLResponse,
                        completionHandler:@escaping (URLSession.ResponseDisposition) -> Void) {
            let id = dataTask.taskIdentifier
            guard let http = response as? HTTPURLResponse, http.url?.host == dataTask.originalRequest?.url?.host else {
                requests.removeValue(forKey:id)?.continuation.resume(throwing:Failure.unavailable)
                return completionHandler(.cancel)
            }
            if http.statusCode != 200 {
                requests.removeValue(forKey:id)?.continuation.resume(returning:.init(status:http.statusCode,data:Data()))
                return completionHandler(.cancel)
            }
            guard http.expectedContentLength < Reply.limit else {
                requests.removeValue(forKey:id)?.continuation.resume(throwing:Failure.unavailable)
                return completionHandler(.cancel)
            }
            completionHandler(.allow)
        }

        func urlSession(_ session:URLSession,dataTask:URLSessionDataTask,didReceive data:Data) {
            let id = dataTask.taskIdentifier
            guard let count = requests[id]?.data.count else { return }
            // Count decoded chunks too, including compressed and chunked bodies.
            guard data.count < Reply.limit - count else {
                requests.removeValue(forKey:id)?.continuation.resume(throwing:Failure.unavailable)
                dataTask.cancel()
                return
            }
            requests[id]?.data.append(data)
        }

        func urlSession(_ session:URLSession,task:URLSessionTask,didCompleteWithError error:Error?) {
            guard let request = requests.removeValue(forKey:task.taskIdentifier) else { return }
            if let error { request.continuation.resume(throwing:error) }
            else { request.continuation.resume(returning:.init(status:200,data:request.data)) }
        }

        func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                        newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {
            guard request.url?.scheme == "https",request.url?.host == task.originalRequest?.url?.host else {
                completionHandler(nil)
                return
            }
            completionHandler(request)
        }
    }
    enum Value: Equatable,Sendable { case weather(WidgetForecast), contributions(ContributionGrid), cities([WeatherPlace]) }
    private let fetch:Fetch
    private let session:URLSession?
    deinit { session?.invalidateAndCancel() }
    private var saved:[URL:(Date,Value)] = [:]
    private var pending:[URL: Task<Value,Error>] = [:]
    init(fetch:Fetch? = nil, configuration:URLSessionConfiguration = .ephemeral) {
        if let fetch { self.fetch = fetch;session = nil;return }
        let config = configuration
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 22
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpAdditionalHeaders = ["Accept-Language":"en-US","User-Agent":"Notchly/2.0 (desktop widget)"]
        config.urlCache = nil
        let loader = Loader()
        let session = URLSession(configuration:config,delegate:loader,delegateQueue:nil)
        self.session = session
        self.fetch = { url in try await loader.load(url,session:session) }
    }
    func cities(_ text:String,language:String) async throws -> [WeatherPlace] {
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return [] }
        var url = URLComponents(string:"https://geocoding-api.open-meteo.com/v1/search")
        url?.queryItems = [URLQueryItem(name:"name",value:String(text.prefix(80))),.init(name:"count",value:"6"),.init(name:"language",value:language)]
        guard let url = url?.url,case .cities(let cities) = try await get(url) else { return [] }
        return cities
    }
    func cached(_ url:URL) -> (Date,Value)? { saved[url] }
    func get(_ url:URL,force:Bool = false) async throws -> Value {
        let allowed = ["github.com","geocoding-api.open-meteo.com","api.open-meteo.com"]
        guard url.scheme == "https",let host = url.host,allowed.contains(host) else { throw Failure.unknown }
        if let (stamp,value) = saved[url],!force && -stamp.timeIntervalSinceNow < (host == "github.com" ? 3600:1200) { return value }
        if let task = pending[url] { return try await task.value }
        let task = Task { [fetch] () throws -> Value in
            let response = try await fetch(url)
            if response.status == 429 { throw Failure.rateLimit }
            if response.status == 404 { throw Failure.notFound }
            let data = response.data
            guard response.status == 200,data.count < Reply.limit else { throw Failure.unavailable }
            if host == "github.com" {
                guard let parsed = ContributionGrid.parse(data) else { throw Failure.unknown }
                return .contributions(parsed)
            }
            if host.hasPrefix("geocoding") { return .cities(try JSONDecoder().decode(WeatherPlace.Results.self,from:data).results ?? []) }
            let value = try JSONDecoder().decode(WidgetForecast.self,from:data)
            guard value.valid else { throw Failure.unknown }
            return .weather(value)
        }
        pending[url] = task
        defer { pending[url] = nil }
        let value = try await task.value
        if saved[url] == nil,saved.count >= 48,let oldest = saved.min(by:{ $0.value.0 < $1.value.0 })?.key { saved.removeValue(forKey:oldest) }
        saved[url] = (Date(),value)
        return value
    }
}
