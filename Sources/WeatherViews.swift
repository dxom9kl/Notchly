import SwiftUI

extension WidgetForecast {
    func local(_ d:Date,_ style:Date.FormatStyle) -> String {
        WidgetCalendars(d,zone:zone.identifier).format(style)
    }
    func timeLeft(_ event:Sun,at now:Date) -> String {
        let seconds = min(8*86400,max(0,event.date.timeIntervalSince(now)))
        let minutes = Int(ceil(seconds/60))
        if minutes >= 1440 { return local(event.date,.dateTime.weekday().day()) }
        return String(format:"−%d:%02d",minutes/60,minutes%60)
    }
}

struct WeatherDetails:View {
    let w:WidgetForecast
    let item:DockEntry
    let date:Date
    private var f:Bool { item.options["fahrenheit"] == "1" }
    private var mph:Bool { item.options["mph"] == "1" }
    private var tint:Color { Color(dock:w.current.is_day == 0 ? 0xc2bcff:0x8cd6fa) }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:13) {
                Image(systemName:w.symbol).symbolRenderingMode(.multicolor).font(.system(size:36))
                VStack(alignment:.leading,spacing:2) {
                    Text(item.options["city"] ?? "").font(.system(size:17,weight:.bold))
                    Text(w.local(date,.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                        .font(.system(size:11,weight:.medium)).opacity(0.75)
                }.lineLimit(1).minimumScaleFactor(0.67)
                Spacer(minLength:1)
                Text(w.temperature(w.current.temperature_2m,fahrenheit:f))
                    .font(.system(size:40,weight:.medium,design:.rounded)).monospacedDigit()
            }.padding(.horizontal,14).frame(height:68)
             .background(LinearGradient(colors:[tint.opacity(0.26),tint.opacity(0.05)],startPoint:.topLeading,endPoint:.bottomTrailing),
                         in:RoundedRectangle(cornerRadius:17))
            HStack(spacing:10) {
                if let angle = w.direction { Image(systemName:"location.north.fill").rotationEffect(.degrees(angle+180)) }
                else { Image(systemName:"wind") }
                Text(w.wind(mph:mph))
                if w.current.wind_gusts_10m != nil {
                    Text(tr("Пориви","Gusts","Порывы")+" "+w.wind(mph:mph,gusts:true)).foregroundStyle(.secondary)
                }
                Spacer(minLength:4)
                if let humidity = WidgetForecast.percent(w.current.relative_humidity_2m) {
                    Label(humidity,systemImage:"humidity.fill")
                }
            }.font(.caption).lineLimit(1).minimumScaleFactor(0.8)
            hours
            days
            solar
        }
    }
    private var hours:some View {
        let indexes = w.nextHours(at:date)
        let names = indexes.map { w.local(w.hour($0),.dateTime.hour().minute()) }
        let frequency = Dictionary(grouping:names,by:{ $0 }).mapValues(\.count)
        return ScrollView(.horizontal) {
            HStack(spacing:6) {
                ForEach(Array(indexes.enumerated()),id:\.element) { n,i in
                    let hour = w.hour(i)
                    let repeated = frequency[names[n],default:0] > 1
                    VStack(spacing:5) {
                        VStack(spacing:1) {
                            Text(names[n]).monospacedDigit()
                            if repeated { Text(w.zone.abbreviation(for:hour) ?? "").foregroundStyle(tint).lineLimit(1) }
                        }.font(.system(size:10,weight:.medium)).foregroundStyle(.secondary)
                        Image(systemName:w.hourlySymbol(i)).symbolRenderingMode(.multicolor).font(.system(size:14))
                        Text(w.temperature(w.hourlyValue(i),fahrenheit:f)).font(.system(size:13,weight:.semibold)).monospacedDigit()
                    }.frame(width:48,height:78)
                        .background(n == 0 ? tint.opacity(0.18):.white.opacity(0.06),in:RoundedRectangle(cornerRadius:13))
                        .help(w.local(hour,.dateTime.weekday().day().hour().minute().timeZone()))
                }
                if indexes.isEmpty { Text("–").foregroundStyle(.secondary) }
            }
        }.scrollIndicators(.hidden).frame(height:78)
    }
    private var days:some View {
        let days = w.nextDays(at:date)
        let all = days.flatMap { i in [w.high(i),w.low(i)].compactMap { $0 } }
        let minimum = all.min(),maximum = all.max()
        return ScrollView {
            VStack(spacing:5) {
                ForEach(days,id:\.self) { i in
                    HStack(spacing:8) {
                        Text(w.local(w.day(i),.dateTime.weekday(.abbreviated).day())).lineLimit(1)
                            .frame(width:56,alignment:.leading)
                        Image(systemName:w.dailySymbol(i)).symbolRenderingMode(.multicolor).frame(width:20)
                        Text(WidgetForecast.percent(w.rain(i)) ?? "").foregroundStyle(tint).frame(width:37,alignment:.leading)
                        Text(w.temperature(w.low(i),fahrenheit:f)).opacity(0.65).frame(width:33,alignment:.trailing)
                        GeometryReader { g in
                            Capsule().fill(.primary.opacity(0.075))
                            if let low = w.low(i),let high = w.high(i),let min = minimum,let max = maximum {
                                let width = Swift.max(1,max-min)
                                let offset = (low-min)/width
                                let span = Swift.max(0,(high-low)/width)
                                let room = Swift.max(0,g.size.width-4)
                                Capsule().fill(LinearGradient(colors:[tint,Color(dock:0xffbe75)],startPoint:.leading,endPoint:.trailing))
                                    .frame(width:span*room+4).offset(x:offset*room)
                            }
                        }.frame(height:5)
                        Text(w.temperature(w.high(i),fahrenheit:f)).fontWeight(.semibold).frame(width:36,alignment:.trailing)
                    }.frame(height:22).font(.system(size:12,weight:.medium)).monospacedDigit().minimumScaleFactor(0.7)
                }
            }.padding(.trailing,3)
        }.scrollIndicators(.automatic)
    }
    private var solar:some View {
        HStack {
            if let index = w.nextDays(at:date).first {
                Label(w.sun(index,rising:true).map { w.local($0.date,.dateTime.hour().minute()) } ?? "–",systemImage:"sunrise.fill")
                Spacer()
                if let next = w.nextSun(at:date) {
                    Label(w.timeLeft(next,at:date),systemImage:"timer").foregroundStyle(.secondary)
                }
                Spacer()
                Label(w.sun(index,rising:false).map { w.local($0.date,.dateTime.hour().minute()) } ?? "–",systemImage:"sunset.fill")
            } else { Text("–") }
        }.font(.system(size:12,weight:.medium)).monospacedDigit().foregroundStyle(Color(dock:0xffc264))
    }
}
