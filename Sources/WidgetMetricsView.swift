import SwiftUI

struct DockMetersFace: View {
    @ObservedObject var monitor:SystemMonitor
    @ObservedObject var metrics:WidgetMetrics
    let widget:DockWidget
    let size:CGSize
    var u:CGFloat { min(size.width,size.height) }
    private func percent(_ v:Double?) -> String { v.map { "\(Int(($0*100).rounded()))%" } ?? "—" }
    static func rate(_ v:Double?) -> String {
        guard let v else { return "—" }
        if v >= 1e6 { return String(format:"%.1f MB/s",v/1e6) }
        return String(format:"%.0f KB/s",v/1e3)
    }
    var body:some View {
        Group {
            switch widget {
            case .network:
                VStack(alignment:.leading,spacing:2) {
                    Text("↓ "+Self.rate(metrics.network?.down)).foregroundStyle(Color(dock:0x77d3ff))
                    Text("↑ "+Self.rate(metrics.network?.up)).foregroundStyle(Color(dock:0xffaffa))
                }.font(.system(size:u*0.235,weight:.semibold,design:.rounded))
            case .cpu:
                ZStack(alignment:.bottomLeading) {
                    SystemTrace(history:monitor.history.map(\.processor),color:Color(dock:0x7cebce))
                        .frame(width:size.width*0.9,height:u*0.49)
                    VStack(alignment:.leading,spacing:0) {
                        Text("CPU").font(.system(size:u*0.19,weight:.semibold)).opacity(0.72)
                        Text(percent(monitor.load?.processor)).font(.system(size:u*0.32,weight:.bold,design:.rounded))
                        Spacer(minLength:0)
                    }.frame(height:u*0.90)
                }
            case .rings:
                ZStack {
                    WidgetRing(value:monitor.load?.processor ?? 0,color:.pink,line:u*0.084)
                    WidgetRing(value:monitor.load?.memory ?? 0,color:.mint,line:u*0.084).padding(u*0.112)
                    WidgetRing(value:metrics.gpu ?? 0,color:.cyan,line:u*0.084).padding(u*0.224)
                }.frame(width:u*0.88,height:u*0.88)
            case .battery:
                let power = metrics.battery
                VStack(spacing:0) {
                    Image(systemName:power?.isCharging == true ? "battery.100.bolt":"battery.\(((power?.level ?? 0)+12)/25*25)percent")
                        .font(.system(size:u*0.38))
                    Text(power.map { "\($0.level)%" } ?? "—").font(.system(size:u*0.245,weight:.semibold,design:.rounded))
                }
            default:
                let storage = widget == .disk
                let number = storage ? metrics.storage?.share:monitor.load?.memory
                VStack(alignment:.leading,spacing:3) {
                    Text(storage ? "SSD":"RAM").font(.system(size:u*0.21,weight:.medium)).opacity(0.74)
                    Text(percent(number)).font(.system(size:u*0.33,weight:.bold,design:.rounded))
                    ProgressView(value:number ?? 0).tint(storage ? .indigo:.mint).controlSize(.mini)
                }.frame(width:size.width*0.87)
            }
        }.minimumScaleFactor(0.52).lineLimit(1).monospacedDigit()
    }
}

struct SystemTrace: View {
    let history: [Double]
    let color: Color
    var body: some View {
        Canvas { c,s in
            guard !history.isEmpty else { return }
            var line = Path()
            let scale = s.width/CGFloat(max(1,SystemMonitor.samples-1))
            for (i,p) in history.enumerated() {
                let x = CGFloat(SystemMonitor.samples-history.count+i)*scale
                let point = CGPoint(x:x,y:max(1,s.height-(s.height-1)*p))
                if i == 0 { line.move(to:point) } else { line.addLine(to:point) }
            }
            c.stroke(line,with:.color(color),lineWidth:1.35)
            line.addLine(to:CGPoint(x:s.width,y:s.height))
            line.addLine(to:CGPoint(x:CGFloat(SystemMonitor.samples-history.count)*scale,y:s.height))
            line.closeSubpath()
            c.fill(line,with:.linearGradient(.init(colors:[color.opacity(0.55),color.opacity(0.04)]),
                                              startPoint:.zero,endPoint:CGPoint(x:0,y:s.height)))
        }
    }
}

struct DockMetersPanel: View {
    @ObservedObject var store:DockStore
    @ObservedObject var metrics:WidgetMetrics
    @ObservedObject var monitor:SystemMonitor
    private func percent(_ v:Double?) -> String { v.map { "\(Int(($0*100).rounded()))%" } ?? "—" }
    private func bytes(_ v:Int64) -> String { ByteCountFormatter.string(fromByteCount:v,countStyle:.file) }
    var body: some View {
        VStack(alignment:.leading,spacing:11) {
            HStack {
                meter("CPU",monitor.load?.processor,.pink)
                meter("RAM",monitor.load?.memory,.mint)
                meter("GPU",metrics.gpu,.cyan)
            }
            SystemTrace(history:monitor.history.map(\.processor),color:.mint).frame(height:54).padding(.vertical,3)
            if let t = monitor.load?.temperature { detail(tr("Температура","Temperature"),"\(Int(t.rounded())) °C") }
            if let net = metrics.network {
                detail(tr("Мережа","Network"),"↓ "+DockMetersFace.rate(net.down)+"   ↑ "+DockMetersFace.rate(net.up))
            }
            if let disk = metrics.storage {
                detail(tr("Вільно","Available"),bytes(disk.free)+" / "+bytes(disk.total))
            }
            if let power = metrics.battery {
                detail(tr("Акумулятор","Battery"),"\(power.level)%"+(power.isCharging ? " ⚡":""))
            }
            Spacer(minLength:0)
            HStack {
                Text(tr("Інтервал","Refresh")).foregroundStyle(.secondary)
                Spacer()
                Picker("",selection:store.textBinding("metrics.pace","2")) {
                    ForEach([1,2,5,10],id:\.self) { Text("\($0) s").tag(String($0)) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            Button(tr("Монітор активності…","Activity Monitor…")) {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.apple.ActivityMonitor") { NSWorkspace.shared.open(url) }
            }.buttonStyle(.link)
        }
    }
    private func meter(_ label:String,_ value:Double?,_ tint:Color) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(percent(value)).font(.system(size:19,weight:.bold,design:.rounded)).monospacedDigit()
            ProgressView(value:value ?? 0).tint(tint)
        }.padding(10).background(.white.opacity(0.058),in:RoundedRectangle(cornerRadius:13))
    }
    private func detail(_ title:String,_ text:String) -> some View {
        HStack { Text(title).foregroundStyle(.secondary); Spacer(); Text(text).monospacedDigit() }.font(.system(size:12))
    }
}
