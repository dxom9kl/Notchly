import SwiftUI

struct DockMetersFace: View {
    @ObservedObject var monitor:SystemMonitor
    @ObservedObject var metrics:WidgetMetrics
    @ObservedObject var powerSource:Power
    let widget:DockWidget
    let size:CGSize
    var volume = ""
    @Environment(\.colorScheme) private var scheme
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
                    Text("↓ "+Self.rate(metrics.network?.down)).foregroundStyle(Color(dock:scheme == .light ? 0x0a6ea8:0x77d3ff))
                    Text("↑ "+Self.rate(metrics.network?.up)).foregroundStyle(Color(dock:scheme == .light ? 0xa3339a:0xffaffa))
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
                    if let gpu = metrics.gpu {
                        WidgetRing(value:gpu,color:.cyan,line:u*0.084).padding(u*0.224)
                    } else { Text("–").font(.caption).foregroundStyle(.secondary) }
                }.frame(width:u*0.88,height:u*0.88)
                    .accessibilityElement(children:.ignore)
                    .accessibilityLabel("CPU "+percent(monitor.load?.processor)+", RAM "+percent(monitor.load?.memory)+", GPU "+percent(metrics.gpu))
            case .battery:
                let power = powerSource.battery
                VStack(spacing:0) {
                    Image(systemName:power == nil ? "desktopcomputer":power?.isCharging == true ? "battery.100.bolt":"battery.\(((power?.level ?? 0)+12)/25*25)percent")
                        .font(.system(size:u*0.38))
                    Text(power.map { "\($0.level)%" } ?? "—").font(.system(size:u*0.245,weight:.semibold,design:.rounded))
                }
            default:
                let storage = widget == .disk
                let disk = MeterVolume.selected(volume,in:metrics.volumes)
                let number = storage ? disk?.share:monitor.load?.memory
                VStack(alignment:.leading,spacing:3) {
                    Text(storage ? (disk?.title ?? "SSD"):"RAM").font(.system(size:u*0.21,weight:.medium)).opacity(0.74)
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
    @ObservedObject var powerSource:Power
    @ObservedObject var monitor:SystemMonitor
    let entry:DockEntry
    let profile:UUID
    private var current:DockEntry {
        store.options.profiles.first { $0.id == profile }?.items.first { $0.id == entry.id } ?? entry
    }
    private var selection:Binding<String> {
        .init(get:{ current.options["volume"] ?? "" },set:{ id in
            guard let disk = MeterVolume.selected(id,in:metrics.volumes) else { return }
            store.edit(entry.id,profile:profile) {
                $0.options["volume"] = id.isEmpty ? nil:id
                $0.options["volumeName"] = id.isEmpty ? nil:disk.title
            }
        })
    }
    private func percent(_ v:Double?) -> String { v.map { "\(Int(($0*100).rounded()))%" } ?? "—" }
    private func bytes(_ v:Int64) -> String { ByteCountFormatter.string(fromByteCount:v,countStyle:.file) }
    private func memory(_ v:UInt64) -> String { ByteCountFormatter.string(fromByteCount:Int64(clamping:v),countStyle:.memory) }
    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                meter("CPU",monitor.load?.processor,.pink)
                meter("RAM",monitor.load?.memory,.mint)
                meter("GPU",metrics.gpu,.cyan)
            }
            SystemTrace(history:monitor.history.map(\.processor),color:.mint).frame(height:54).padding(.vertical,3)
            if let used = monitor.load?.usedMemory {
                detail(tr("Пам’ять","Memory","Память"),memory(used)+" / "+memory(ProcessInfo.processInfo.physicalMemory))
            }
            if let t = monitor.load?.temperature { detail(tr("Температура","Temperature"),"\(Int(t.rounded())) °C") }
            if let net = metrics.network {
                detail(tr("Мережа","Network"),"↓ "+DockMetersFace.rate(net.down)+"   ↑ "+DockMetersFace.rate(net.up))
            }
            volumeRow
            if let power = powerSource.battery {
                let source = power.onAC ? tr("Адаптер","Power adapter","Адаптер"):tr("Акумулятор","Battery")
                let time = power.minutes.map { String(format:"  ·  %d:%02d",$0/60,$0%60) } ?? ""
                detail(source,"\(power.level)%"+(power.isCharging ? " ⚡":"")+time)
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
    private var volumeRow:some View {
        let key = selection.wrappedValue
        let disk = MeterVolume.selected(key,in:metrics.volumes)
        return VStack(alignment:.leading,spacing:6) {
            if entry.widget == .disk {
                HStack {
                    Picker(tr("Том","Volume","Том"),selection:selection) {
                        if disk == nil { Text(current.options["volumeName"] ?? "—").tag(key) }
                        ForEach(metrics.volumes) { item in Text(item.title).tag(item.id) }
                    }.controlSize(.small).frame(maxWidth:.infinity)
                    Button {
                        if let disk,disk.stillMounted() { NSWorkspace.shared.open(disk.root) }
                    } label:{ Image(systemName:"folder") }
                        .help(tr("Показати у Finder","Show in Finder","Показать в Finder")).disabled(disk == nil)
                }
            }
            if let disk {
                detail(tr("Вільно","Available"),bytes(disk.free)+" / "+bytes(disk.total))
            } else if entry.widget == .disk && !key.isEmpty {
                Label(tr("Том не під’єднано","Volume disconnected","Том отключён"),systemImage:"externaldrive.badge.xmark")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }
    private func meter(_ label:String,_ value:Double?,_ tint:Color) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(percent(value)).font(.system(size:19,weight:.bold,design:.rounded)).monospacedDigit()
            ProgressView(value:value ?? 0).tint(tint)
        }.padding(10).background(.white.opacity(0.058),in:RoundedRectangle(cornerRadius:13))
            .accessibilityElement(children:.ignore).accessibilityLabel(label).accessibilityValue(percent(value))
    }
    private func detail(_ title:String,_ text:String) -> some View {
        HStack { Text(title).foregroundStyle(.secondary); Spacer(); Text(text).monospacedDigit() }.font(.system(size:12))
    }
}
