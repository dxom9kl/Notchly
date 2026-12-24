import SwiftUI

struct WidgetRing: View {
    let value: Double
    let color: Color
    var track: Color = .white
    var line: CGFloat = 3
    var body: some View {
        ZStack {
            Circle().stroke(track.opacity(0.18),lineWidth:line)
            Circle().trim(from:0,to:min(1,max(0,value)))
                .stroke(color,style:StrokeStyle(lineWidth:line,lineCap:.round)).rotationEffect(.degrees(-90))
        }.padding(line/2)
    }
}

struct WidgetClockFace: View {
    let entry: DockEntry
    let widget: DockWidget
    let theme: DockTheme
    let size: CGSize
    var sample = false
    private var u: CGFloat { min(size.width,size.height) }
    private var fine: Bool { widget == .seconds && !sample }
    private var zone: String? { entry.options["zone"] ?? (widget == .world ? "America/New_York":nil) }

    var body: some View {
        if sample {
            face(WidgetCalendars(Date(),zone:zone))
        } else {
            let now = Date().timeIntervalSinceReferenceDate
            let interval: Double = fine ? 1:60
            TimelineView(.periodic(from:Date(timeIntervalSinceReferenceDate:floor(now/interval)*interval),by:interval)) { tick in
                face(WidgetCalendars(tick.date,zone:zone))
            }
        }
    }
    private func font(_ scale:CGFloat,_ weight:Font.Weight = .semibold) -> Font {
        .system(size:u*scale,weight:weight,design:.rounded).monospacedDigit()
    }
    @ViewBuilder private func face(_ clock: WidgetCalendars) -> some View {
        let digits = clock.digits, time = digits.hours+":"+digits.minutes
        let hour = String(clock.int(.hour))+":"+digits.minutes
        let short = clock.format(.dateTime.weekday(.abbreviated)).capitalized
        let day = clock.format(.dateTime.weekday(.abbreviated)).uppercased()
        let month = clock.format(.dateTime.month(.abbreviated)).uppercased()
        Group {
            switch widget {
            case .dial,.watch:
                AnalogClock(clock:clock,vintage:widget == .watch).frame(width:u*0.79,height:u*0.79)
            case .dayTime,.world,.bigTime:
                VStack(spacing:0) {
                    Text(widget == .world ? time:hour).font(font(widget == .bigTime ? 0.46:widget == .world ? 0.29:0.34))
                    if widget == .world {
                        let city = zone == "America/New_York" ? tr("Нью-Йорк","New York","Нью-Йорк"):String(zone?.split(separator:"/").last ?? "").replacingOccurrences(of:"_",with:" ")
                        Text(city).font(font(0.19)).opacity(0.66)
                    } else {
                        let date = widget == .bigTime ? clock.format(.dateTime.month(.abbreviated).day()):String(clock.int(.day))
                        Text(short+", "+date).font(font(0.19)).opacity(0.66)
                    }
                }.padding(.horizontal,5)
            case .time,.seconds:
                Text(widget == .seconds ? time+":"+digits.seconds:hour)
                    .font(font(widget == .seconds ? 0.34:0.31))
            case .dayRing:
                ZStack {
                    WidgetRing(value:clock.dayShare,color:theme.accent,track:theme.foreground,line:u*0.08)
                    Text("\(Int(clock.dayShare*100))%").font(font(0.25))
                }.frame(width:u*0.84,height:u*0.84)
            case .stacked:
                VStack(spacing:-u*0.018) {
                    Text(digits.hours).font(font(0.34,.bold))
                    Text(digits.minutes).font(font(0.34,.bold)).opacity(0.58)
                }
            case .flip:
                HStack(spacing:0) {
                    ForEach([0,1],id:\.self) { part in
                        let text = part == 0 ? digits.hours:digits.minutes
                        if part == 1 { Text(":").font(font(0.33)).opacity(0.62).frame(width:u*0.14) }
                        Text(text).font(font(0.47,.bold)).foregroundStyle(.white)
                            .contentTransition(.numericText()).animation(.snappy(duration:0.32),value:text)
                            .frame(width:u*0.9,height:u*0.79)
                            .background(Color.white.opacity(0.135),in:RoundedRectangle(cornerRadius:u*0.13))
                            .overlay { Rectangle().fill(.white.opacity(0.19)).frame(height:0.8) }
                    }
                }
            case .dayNumber:
                VStack(spacing:-1) {
                    Text("\(clock.int(.day))").font(font(0.49))
                    Text(month.lowercased()).font(font(0.20)).opacity(0.63)
                }
            case .calendar:
                VStack(spacing:0) {
                    Text(day).font(font(0.17,.bold)).foregroundStyle(Color(dock:0xff6258))
                    Text("\(clock.int(.day))").font(font(0.34))
                }.frame(width:u*0.78,height:u*0.78).background(.white.opacity(0.11),in:RoundedRectangle(cornerRadius:u*0.16))
            case .dateLine:
                VStack(alignment:.leading,spacing:0) {
                    Text(clock.format(.dateTime.weekday(.wide))).font(font(0.20))
                    Text(clock.format(.dateTime.month(.wide).day())).font(font(0.29))
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,9)
            case .monthDots,.yearDots:
                dots(clock,year:widget == .yearDots)
            case .week:
                HStack(spacing:u*0.035) {
                    ForEach(clock.dates(month:false),id:\.self) { d in
                        let today = clock.calendar.isDate(d,inSameDayAs:clock.date)
                        let c = WidgetCalendars(d,zone:zone)
                        VStack(spacing:3) {
                            Text(c.format(.dateTime.weekday(.narrow))).opacity(0.75)
                            Text("\(c.int(.day))").font(font(0.257,.bold))
                        }.font(font(0.19)).frame(width:u*0.44,height:u*0.81)
                            .background(today ? Color.blue:.clear,in:RoundedRectangle(cornerRadius:6))
                    }
                }
            default: EmptyView()
            }
        }.lineLimit(1).minimumScaleFactor(0.45).foregroundStyle(theme.foreground)
    }

    private func dots(_ clock:WidgetCalendars,year:Bool) -> some View {
        let values = clock.ordinal(year:year)
        let fraction = (Double(values.today)-1+clock.dayShare)/Double(max(1,values.count))
        let n = year ? 52:values.count
        let complete = year ? Int(fraction*52):values.today
        return VStack(spacing:1) {
            DotGrid(count:n,today:complete,columns:year ? 13:11,color:Color(dock:0x188ffe))
                .frame(height:u*0.5)
            HStack {
                Text(year ? String(clock.int(.year)):clock.format(.dateTime.month(.wide))).opacity(0.64)
                Spacer()
                Text("\(Int(fraction*100))%")
            }.font(font(0.19,.bold))
        }.padding(.horizontal,8)
    }
}

struct AnalogClock: View {
    let clock: WidgetCalendars
    var vintage = false
    var body: some View {
        Canvas { c,s in
            let radius = min(s.width,s.height)/2
            let ink = vintage ? Color.black:Color.white
            c.translateBy(x:s.width/2,y:s.height/2)
            c.scaleBy(x:radius,y:radius)
            let circle = Path(ellipseIn:CGRect(x:-0.95,y:-0.95,width:1.90,height:1.90))
            if vintage { c.fill(circle,with:.color(.white)) }
            else {
                c.stroke(circle,with:.color(.white.opacity(0.14)),lineWidth:0.105)
                var daylight = Path()
                daylight.addArc(center:.zero,radius:0.95,startAngle:.degrees(180),endAngle:.degrees(360),clockwise:false)
                c.stroke(daylight,with:.color(Color(dock:0xf3c739)),style:StrokeStyle(lineWidth:0.105,lineCap:.round))
            }
            func line(_ turn:Double,_ start:Double,_ length:Double,_ width:Double,_ color:Color) {
                let angle = turn*2*Double.pi, x = sin(angle),y = -cos(angle)
                var p = Path()
                p.move(to:.init(x:start*x,y:start*y)); p.addLine(to:.init(x:length*x,y:length*y))
                c.stroke(p,with:.color(color),style:StrokeStyle(lineWidth:width,lineCap:.round))
            }
            let minute = Double(clock.int(.minute))/60
            line((Double(clock.int(.hour))+minute)/12,0,0.49,0.108,ink)
            line(minute,0,0.72,0.082,ink)
        }
    }
}

struct DotGrid: View {
    let count: Int
    let today: Int
    let columns: Int
    let color: Color
    var body: some View {
        Canvas { c,s in
            let rows = max(1,(count+columns-1)/columns)
            let gap = min(s.width/CGFloat(columns),s.height/CGFloat(rows))
            let start = CGPoint(x:(s.width-gap*CGFloat(columns))/2,y:(s.height-gap*CGFloat(rows))/2)
            for i in 0..<count {
                let x = start.x+CGFloat(i%columns)*gap, y = start.y+CGFloat(i/columns)*gap
                let box = CGRect(x:x,y:y,width:gap,height:gap).insetBy(dx:gap*0.15,dy:gap*0.15)
                let mark:Color = i < today ? color:.white.opacity(0.17)
                c.fill(Path(ellipseIn:box),with:.color(mark))
            }
        }
    }
}

struct WorldClockPanel: View {
    let entry: DockEntry
    @State private var cities = ["America/Los_Angeles","Europe/Kyiv","Europe/London","Asia/Tokyo"]
    var body: some View {
        TimelineView(.periodic(from:Date(),by:1)) { context in
            let local = WidgetCalendars(context.date,zone:entry.options["zone"])
            HStack(spacing:14) {
                AnalogClock(clock:local).frame(width:81,height:81)
                VStack(alignment:.leading,spacing:2) {
                    Text(local.format(.dateTime.hour().minute().second())).font(.system(size:25,weight:.bold,design:.rounded)).monospacedDigit()
                    Text(local.format(.dateTime.weekday().month().day())).foregroundStyle(.secondary)
                }
            }.frame(maxWidth:.infinity)
            ForEach(cities,id:\.self) { id in
                let clock = WidgetCalendars(context.date,zone:id)
                HStack {
                    Text(id.split(separator:"/").last.map(String.init)?.replacingOccurrences(of:"_",with:" ") ?? id)
                    Spacer()
                    Text(clock.format(.dateTime.hour().minute())).monospacedDigit().fontWeight(.medium)
                }.padding(.horizontal,13).frame(height:32).background(.white.opacity(0.07),in:RoundedRectangle(cornerRadius:10))
            }
        }
    }
}
