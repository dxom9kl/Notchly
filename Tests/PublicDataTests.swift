import Foundation

@main
struct PublicDataTests {
    static func main() throws {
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
        let now = WidgetForecast.Current(time:"2026-12-31T12:30",temperature_2m:0,apparent_temperature:-2,wind_speed_10m:16,
                                         wind_direction_10m:80,relative_humidity_2m:75,weather_code:2,is_day:1)
        let hours = WidgetForecast.Hours(time:["2026-12-31T11:00","2026-12-31T12:00","2026-12-31T13:00"],temperature_2m:[0,2],weather_code:[1,0])
        let days = WidgetForecast.Days(time:[],sunrise:[],sunset:[],temperature_2m_min:[],temperature_2m_max:[],weather_code:[])
        let weather = WidgetForecast(current:now,daily:days,hourly:hours)
        precondition(weather.upcoming == [1])
        precondition(weather.temperature(0,fahrenheit:true) == "32°" && weather.wind(mph:true) == "10 mph")
        print("Public data parsers, URL construction, units and incomplete series passed")
    }
}
