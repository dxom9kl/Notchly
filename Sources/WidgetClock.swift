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
    private var fine: Bool { [.seconds,.dial,.watch].contains(widget) && !sample }
    private var zone: String? { entry.options["zone"] }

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
        let day = clock.format(.dateTime.weekday(.abbreviated)).uppercased()
        let month = clock.format(.dateTime.month(.abbreviated)).uppercased()
        Group {
            switch widget {
            case .dial,.watch:
                AnalogClock(clock:clock,vintage:widget == .watch).frame(width:u*0.98,height:u*0.98)
            case .dayTime,.world:
                VStack(spacing:0) {
                    Text(widget == .world ? (zone?.split(separator:"/").last.map(String.init) ?? tr("Місцевий","Local")).replacingOccurrences(of:"_",with:" "):day)
                        .font(font(0.23)).foregroundStyle(theme.accent.opacity(0.85))
                    Text(time).font(font(0.4))
                }
            case .time,.bigTime,.seconds:
                Text(widget == .seconds ? time+":"+digits.seconds:time)
                    .font(font(widget == .bigTime ? 0.76:widget == .seconds ? 0.38:0.5,widget == .bigTime ? .bold:.semibold))
            case .dayRing:
                ZStack {
                    WidgetRing(value:clock.dayShare,color:theme.accent,track:theme.foreground,line:u*0.08)
                    Text("\(Int(clock.dayShare*100))%").font(font(0.25))
                }.frame(width:u*0.94,height:u*0.94)
            case .stacked:
                VStack(spacing:-u*0.1) {
                    Text(digits.hours).font(font(0.47,.bold))
                    Text(digits.minutes).font(font(0.47,.bold)).foregroundStyle(theme.accent)
                }
            case .flip:
                HStack(spacing:3) {
                    ForEach([0,1],id:\.self) { part in
                        let text = part == 0 ? digits.hours:digits.minutes
                        Text(text).font(font(0.46,.bold)).foregroundStyle(.white)
                            .contentTransition(.numericText()).animation(.snappy(duration:0.32),value:text)
                            .padding(.horizontal,4).frame(height:u*0.83)
                            .background(LinearGradient(colors:[Color(dock:0x454450),Color(dock:0x18171e)],startPoint:.top,endPoint:.bottom),in:RoundedRectangle(cornerRadius:u*0.14))
                            .overlay { Rectangle().fill(.black.opacity(0.6)).frame(height:1) }
                    }
                }
            case .dayNumber,.calendar:
                VStack(spacing:-2) {
                    Text(widget == .dayNumber ? month:day).font(font(0.21,.bold)).foregroundStyle(Color(dock:0xe45551))
                    Text("\(clock.int(.day))").font(font(0.51,widget == .dayNumber ? .heavy:.regular)).foregroundStyle(Color(dock:0x242128))
                }.frame(width:u*0.86,height:u*0.87).background(Color(dock:0xfff8f2),in:RoundedRectangle(cornerRadius:u*0.19))
            case .dateLine:
                VStack(spacing:1) {
                    Text(clock.format(.dateTime.weekday(.wide))).font(font(0.25)).opacity(0.74)
                    Text(clock.format(.dateTime.month(.abbreviated).day())).font(font(0.39,.bold))
                }
            case .monthDots,.yearDots:
                let year = widget == .yearDots, values = clock.ordinal(year:year)
                DotGrid(count:values.count,today:values.today,columns:year ? 37:7,color:theme.accent)
                    .frame(width:size.width*0.94,height:u*0.88)
            case .week:
                HStack(spacing:4) {
                    ForEach(clock.dates(month:false),id:\.self) { d in
                        let today = clock.calendar.isDate(d,inSameDayAs:clock.date)
                        let c = WidgetCalendars(d,zone:zone)
                        VStack(spacing:3) {
                            Text(c.format(.dateTime.weekday(.narrow))).opacity(0.75)
                            Text("\(c.int(.day))").foregroundStyle(today ? theme.colors[0]:theme.foreground)
                                .frame(width:u*0.38,height:u*0.38).background(today ? theme.accent:.clear,in:Circle())
                        }.font(font(0.21))
                    }
                }
            default: EmptyView()
            }
        }.lineLimit(1).minimumScaleFactor(0.45).foregroundStyle(theme.foreground)
    }
}

struct AnalogClock: View {
    let clock: WidgetCalendars
    var vintage = false
    var body: some View {
        Canvas { c,s in
            let radius = min(s.width,s.height)/2
            let ink = vintage ? Color(dock:0xffe8c5):Color(dock:0x1c1d28)
            c.translateBy(x:s.width/2,y:s.height/2)
            c.scaleBy(x:radius,y:radius)
            let circle = Path(ellipseIn:CGRect(x:-0.97,y:-0.97,width:1.94,height:1.94))
            c.fill(circle,with:.color(vintage ? Color(dock:0x22232c):Color(dock:0xfffbf4)))
            c.stroke(circle,with:.color(vintage ? Color(dock:0xba9f77):.white.opacity(0.9)),lineWidth:0.035)
            func line(_ turn:Double,_ start:Double,_ length:Double,_ width:Double,_ color:Color) {
                let angle = turn*2*Double.pi, x = sin(angle),y = -cos(angle)
                var p = Path()
                p.move(to:.init(x:start*x,y:start*y)); p.addLine(to:.init(x:length*x,y:length*y))
                c.stroke(p,with:.color(color),style:StrokeStyle(lineWidth:width,lineCap:.round))
            }
            for i in 0..<60 {
                let big = i%5 == 0
                if vintage || big { line(Double(i)/60,big ? 0.74:0.83,0.89,big ? 0.048:0.016,ink.opacity(big ? 0.78:0.4)) }
            }
            let second = Double(clock.int(.second))/60
            let minute = (Double(clock.int(.minute))+second)/60
            line((Double(clock.int(.hour))+minute)/12,0,0.48,0.106,ink)
            line(minute,0,0.71,0.073,ink)
            line(second,-0.15,0.73,0.042,vintage ? .orange:.red)
            c.fill(Path(ellipseIn:.init(x:-0.061,y:-0.061,width:0.122,height:0.122)),with:.color(.red))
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
                let mark:Color = i+1 == today ? Color(dock:0xff9854):color.opacity(i < today ? 1:0.19)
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
