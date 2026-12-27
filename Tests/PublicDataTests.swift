import Foundation

@main
struct PublicDataTests {
    // A short valid body with an oversized declared length must be rejected.
    // The chunked case never finishes, so it must fail during streaming.
    private final class LocalReply:URLProtocol {
        override class func canInit(with request:URLRequest) -> Bool { true }
        override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let url = request.url!
            let kind = url.lastPathComponent
            let fields = kind == "declared" ? ["Content-Length":String(DockPublicData.Reply.limit)]:[:]
            let response = HTTPURLResponse(url:url,statusCode:kind == "busy" ? 429:200,httpVersion:nil,headerFields:fields)!
            client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
            if kind == "streamed" {
                let block = Data(repeating:0,count:DockPublicData.Reply.limit/2)
                client?.urlProtocol(self,didLoad:block)
                client?.urlProtocol(self,didLoad:block)
                return
            }
            client?.urlProtocol(self,didLoad:Data(#"{"results":[]}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    actor FakeService {
        var count = 0
        var code = 200
        var body:Data
        init(_ data:Data) { body = data }
        func respond(_ code:Int) { self.code = code }
        func replace(_ bytes:Data) { body = bytes }
        func load(_ url:URL) async throws -> DockPublicData.Reply {
            count += 1
            try await Task.sleep(for:.milliseconds(25))
            return .init(status:code,data:body)
        }
    }
    static func main() async throws {
        precondition(ContributionGrid.url("example-contributor") != nil)
        for name in ["../../","a/b","",String(repeating:"z",count:40),"foo@bar", "bad?user=foo","http://example.com"] {
            precondition(ContributionGrid.url(name) == nil)
        }
        let page = """
        <td data-date="2026-03-05" data-level="4" id="b"></td>
        <td data-date="2026-03-01" data-level="0" id="a"></td>
        <tool-tip for="a">No contributions on March 1st.</tool-tip>
        <tool-tip for="b">12 contributions on March 5th.</tool-tip>
        """
        let result = ContributionGrid.parse(Data(page.utf8))
        precondition(result?.days.map(\.level) == [0,4] && result?.total == 12)
        let full = ContributionGrid(days:(1...7).map { .init(date:String($0),level:$0 == 7 ? 0:1,count:$0 == 7 ? 0:$0) })
        precondition(full.recent == .init(today:0,week:21,streak:6))
        precondition(result?.recent.week == nil && result?.recent.streak == 1)
        precondition(ContributionGrid(days:[]).recent == .init(today:nil,week:nil,streak:0))
        precondition(ContributionGrid.parse(Data("no graph".utf8)) == nil)
        precondition(WidgetForecast.url(.infinity,45) == nil && WidgetForecast.url(10,-200) == nil)
        precondition(WidgetForecast.url(50.45,30.523)?.host == "api.open-meteo.com")
        let base = Date(timeIntervalSince1970:1793491200)
        let now = WidgetForecast.Current(time:base.timeIntervalSince1970+30*60,temperature_2m:0,apparent_temperature:-2,
            wind_speed_10m:16,wind_direction_10m:360,relative_humidity_2m:75,weather_code:2,is_day:1,wind_gusts_10m:33)
        let hours = WidgetForecast.Hours(time:(-1...30).map { base.timeIntervalSince1970+Double($0*3600) },
            temperature_2m:[0,2,nil],weather_code:[1,0])
        let days = WidgetForecast.Days(time:[base.timeIntervalSince1970],sunrise:[base.timeIntervalSince1970+8*3600],
            sunset:[base.timeIntervalSince1970+15*3600],temperature_2m_min:[-4],temperature_2m_max:[],weather_code:[2])
        let weather = WidgetForecast(current:now,daily:days,hourly:hours,timezone:"America/Los_Angeles")
        precondition(weather.valid && weather.nextHours(at:weather.observed) == Array(1...24))
        precondition(weather.temperature(0,fahrenheit:true) == "32°" && weather.wind(mph:true) == "10 mph")
        precondition(weather.temperature(nil,fahrenheit:true) == "–" && weather.temperature(.infinity,fahrenheit:true) == "–")
        precondition(weather.wind(mph:false,gusts:true) == "33 km/h" && weather.direction == 0)
        precondition(weather.high(0) == nil && weather.low(0) == -4 && weather.hourlyValue(3) == nil && weather.hourlySymbol(4) == "minus")
        precondition(weather.nextSun(at:base)?.rising == true && weather.nextSun(at:base+8*3600)?.rising == false)
        precondition(weather.nextSun(at:base+16*3600) == nil)
        // Nov 1, 2026, 01:00 occurs twice in California.
        var california = Calendar(identifier:.gregorian)
        california.timeZone = weather.zone
        let folds = weather.nextHours(at:base).map { weather.hour($0) }.filter { california.component(.hour,from:$0) == 1 }
        precondition(folds.count == 2 && folds[1].timeIntervalSince(folds[0]) == 3600)
        precondition(weather.zone.secondsFromGMT(for:folds[1]) != weather.zone.secondsFromGMT(for:folds[0]))
        let sparse = Data(#"{"current":{"time":1793491200,"wind_direction_10m":0,"wind_speed_10m":0},"daily":{"time":[1793491200],"sunrise":[null],"sunset":[0]},"hourly":{"time":[1793491200,1793494800],"temperature_2m":[-116.5,null]},"utc_offset_seconds":20700}"#.utf8)
        let polar = try JSONDecoder().decode(WidgetForecast.self,from:sparse)
        precondition(polar.valid && polar.direction == nil && polar.nextSun(at:base) == nil && polar.zone.secondsFromGMT() == 20700)
        precondition(polar.wind(mph:false) == "0 km/h" && polar.temperature(polar.hourlyValue(0),fahrenheit:false) == "-117°")
        precondition(polar.hourlyValue(1) == nil && polar.current.temperature_2m == nil && polar.rain(0) == nil)
        let url = WidgetForecast.url(23.4101,53.9840)!
        precondition(url == WidgetForecast.url(23.4109,53.9844) && url.absoluteString.contains("timeformat=unixtime"))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LocalReply.self]
        let bounded = DockPublicData(configuration:config)
        let local = URL(string:"https://geocoding-api.open-meteo.com/")!
        for kind in ["declared","streamed","busy"] {
            do { _ = try await bounded.get(local.appendingPathComponent(kind));preconditionFailure() }
            catch { precondition(error as? DockPublicData.Failure == (kind == "busy" ? .rateLimit:.unavailable)) }
        }
        let valid = try await bounded.get(local.appendingPathComponent("ok"))
        precondition(valid == .cities([]))
        let spy = FakeService(sparse)
        let source = DockPublicData(fetch:{ try await spy.load($0) })
        try await withThrowingTaskGroup(of:DockPublicData.Value.self) { tasks in
            for _ in 0..<20 { tasks.addTask { try await source.get(url) } }
            for try await item in tasks { precondition(item == .weather(polar)) }
        }
        let first = await spy.count
        precondition(first == 1)
        let cache = try await source.get(url)
        let second = await spy.count
        precondition(cache == .weather(polar) && second == 1)
        for (code,failure) in [(429,DockPublicData.Failure.rateLimit),(404,.notFound),(500,.unavailable)] {
            await spy.respond(code)
            do { _ = try await source.get(url,force:true);preconditionFailure() }
            catch { precondition(error as? DockPublicData.Failure == failure) }
            let cached = await source.cached(url)
            precondition(cached?.1 == .weather(polar))
        }
        await spy.respond(200)
        let gitURL = ContributionGrid.url("public-user")!
        do { _ = try await source.get(gitURL);preconditionFailure() }
        catch { precondition(error as? DockPublicData.Failure == .unknown) }
        await spy.replace(Data(page.utf8))
        let grid = try await source.get(gitURL)
        precondition(grid == .contributions(result!))
        print("PASS — public GitHub calendar, rate limit, 20 readers share one forecast, DST folds, midnight, polar gaps, units and offline cache")
    }
}
