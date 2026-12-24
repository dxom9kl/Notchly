import SwiftUI

struct AgentTokenGraph:View {
    enum Form:String,CaseIterable { case columns,line,area }
    let days:[AgentTotals.Day]
    @Binding var inspecting:Date?
    let style:Form
    @Environment(\.accessibilityReduceMotion) private var quiet
    var animate = true
    private var maxTotal:Int { max(1,days.map(\.total).max() ?? 1) }

    var body:some View {
        let maxValue = CGFloat(maxTotal)
        HStack(spacing:0) {
            ForEach(days) { day in
                Color.clear
                    .background(day.date == inspecting ? Color.white.opacity(0.12):.clear,in:RoundedRectangle(cornerRadius:3))
                    .contentShape(Rectangle())
                    .onHover { over in
                        if over { inspecting = day.date }
                        else if inspecting == day.date { inspecting = nil }
                    }
                    .accessibilityElement(children:.ignore)
                    .accessibilityLabel(day.date.formatted(date:.abbreviated,time:.omitted))
                    .accessibilityValue(day.reported ? day.total.formatted():tr("Немає даних","No data","Нет данных"))
            }
        }.frame(height:69)
            .background {
                Canvas { ctx,size in
                    guard !days.isEmpty else { return }
                    let base = size.height-3
                    let stride = size.width/CGFloat(days.count)
                    let sampleWidth = max(1,stride-2)
                    func y(_ n:Int) -> CGFloat { base-(base-2)*CGFloat(n)/maxValue }
                    func dot(_ x:CGFloat,_ y:CGFloat,_ tint:Color,_ r:CGFloat = 1.65) {
                        ctx.fill(Path(ellipseIn:CGRect(x:x-r,y:y-r,width:r*2,height:r*2)),with:.color(tint))
                    }
                    func bar(_ x:CGFloat,_ top:CGFloat,_ bottom:CGFloat,_ color:Color) {
                        let box = CGRect(x:x-sampleWidth/2,y:top,width:sampleWidth,height:max(0,bottom-top))
                        if box.height > 0 { ctx.fill(Path(roundedRect:box,cornerRadius:min(2,box.height/2)),with:.color(color)) }
                    }
                    let blue = AgentPixels.color(.codex)
                    let orange = AgentPixels.color(.claude)
                    for (i,day) in days.enumerated() {
                        let x = (CGFloat(i)+0.5)*stride
                        if !day.reported { dot(x,base,.white.opacity(0.28));continue }
                        if day.total == 0 { bar(x,base-1.5,base+1.5,.white.opacity(0.62));continue }
                        if style == .columns {
                            bar(x,y(day.total),y(day.codex),orange)
                            bar(x,y(day.codex),base,blue)
                            if day.total > 0,y(day.total) > base-1.8 { dot(x,base,day.codex > 0 ? blue:orange,1) }
                        }
                    }
                    guard style != .columns else { return }
                    for (isCodex,tint) in [(true,blue),(false,orange)] {
                        var points = [CGPoint]()
                        func trace() {
                            defer { points.removeAll(keepingCapacity:true) }
                            guard let first = points.first,let last = points.last else { return }
                            guard points.count > 1 else { dot(first.x,first.y,tint,2); return }
                            let line = Path { $0.addLines(points) }
                            if style == .area {
                                var fill = line
                                fill.addLine(to:CGPoint(x:last.x,y:base))
                                fill.addLine(to:CGPoint(x:first.x,y:base))
                                fill.closeSubpath()
                                ctx.fill(fill,with:.linearGradient(.init(colors:[tint.opacity(0.44),tint.opacity(0.04)]),
                                        startPoint:.zero,endPoint:.init(x:0,y:base)))
                            }
                            ctx.stroke(line,with:.color(tint),style:.init(lineWidth:2,lineCap:.round,lineJoin:.round))
                        }
                        for (i,day) in days.enumerated() {
                            guard isCodex ? day.codexReported:day.claudeReported else { trace();continue }
                            let point = CGPoint(x:(CGFloat(i)+0.5)*stride,y:y(isCodex ? day.codex:day.claude))
                            points.append(point)
                            if day.date == inspecting { dot(point.x,point.y,tint,3.5) }
                        }
                        trace()
                    }
                }.id(style)
                    .transition(.opacity)
                    .animation(quiet || !animate ? nil:.easeOut(duration:0.18),value:style)
            }
    }
}

struct AgentModelTotals:View {
    let day:AgentTotals.Day
    @State private var expanded = false
    private var entries:[String] {
        day.models.keys.sorted { a,b in
            let counts = (day.models[a] ?? 0,day.models[b] ?? 0)
            return counts.0 == counts.1 ? a < b:counts.0 > counts.1
        }
    }
    var body:some View {
        if day.reported {
            DisclosureGroup(isExpanded:$expanded) {
                VStack(alignment:.leading,spacing:6) {
                    ForEach(entries,id:\.self) { model in
                        total(model,day.models[model] ?? 0)
                    }
                    if day.unclassified > 0 || entries.isEmpty {
                        total(tr("Модель не вказана","Model unavailable","Модель не указана"),day.unclassified)
                    }
                }.padding(.top,4)
            } label: {
                GroupLabel(text:tr("За моделями","By model","По моделям"),isOpen:$expanded).font(.callout)
            }
        }
    }
    private func total(_ label:String,_ count:Int) -> some View {
        HStack {
            Text(verbatim:label).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            Spacer(minLength:8)
            Text(count.formatted()).monospacedDigit()
        }.font(.caption)
    }
}
