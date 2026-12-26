import SwiftUI

/// Expanded details use the same sampling loop as the compact tiles.
struct MonitorProPage: View {
    static let height: CGFloat = 212
    @ObservedObject var monitor: SystemMonitor
    let back: () -> Void
    @State private var byMemory = false
    private var load: SystemLoad? { monitor.load }
    private var tint: Color { byMemory ? obBlue : obLilac }
    private var ranking: [SystemLoad.App] { (byMemory ? load?.topMemory : load?.topCPU) ?? [] }

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 12) {
                Button(action: back) {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                        Text("Monitor Pro").font(.system(size: 13, weight: .semibold, design: .rounded))
                    }
                    .padding(.horizontal, 10).frame(height: 26).tile(in: Capsule())
                }.buttonStyle(SoftAction()).keySpot("monitor.back", first: true, round: 13, act: back)
                    .help(tr("Огляд і значки меню", "Overview and menu bar icons", "Обзор и значки меню"))
                Spacer(minLength: 0)
                metric("cpu", "CPU", load.map { SystemLoad.percent($0.processor) }, load?.processorLevel, obLilac)
                metric("memorychip", "RAM", load.map { SystemLoad.percent($0.memory) }, load?.memoryLevel, obBlue)
                metric("thermometer.medium", "", load?.degrees, load?.temperatureLevel, obGreen)
            }.frame(height: 27)
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text(tr("Програми", "Apps", "Приложения")).font(.system(size: 12, weight: .semibold))
                        Spacer()
                        HStack(spacing: 2) {
                            sort("CPU", memory: false)
                            sort("RAM", memory: true)
                        }.padding(2).background(.white.opacity(0.06), in: Capsule())
                    }.frame(height: 25)
                    if ranking.isEmpty {
                        Text(tr("Збір даних…", "Sampling…", "Сбор данных…"))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ForEach(ranking.prefix(5), id: \.path) { app in appRow(app) }
                    }
                }.padding(.horizontal, 11).padding(.vertical, 9)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).tile()

                VStack(spacing: 8) {
                    network(down: true)
                    network(down: false)
                }.frame(width: 163)
            }
        }
        .frame(width: SectionID.contentWidth, height: Self.height)
        .foregroundStyle(.white)
    }

    private func metric(_ symbol:String, _ title:String, _ value:String?, _ level:SystemLoad.Level?, _ tint:Color) -> some View {
        HStack(spacing:4) {
            Image(systemName:symbol).foregroundStyle(level?.color(tint) ?? tint)
            if !title.isEmpty { Text(title).foregroundStyle(.white.opacity(0.62)) }
            Text(value ?? "—").monospacedDigit()
        }.font(.system(size:11.5,weight:.semibold)).accessibilityElement(children:.combine)
    }

    private func sort(_ title:String, memory:Bool) -> some View {
        let active = memory == byMemory
        return Button { byMemory = memory } label: {
            Text(title).font(.system(size:10.5,weight:.bold)).frame(width:43,height:20)
                .foregroundStyle(active ? tint : .white.opacity(0.65))
                .background(active ? tint.opacity(0.19) : Color.clear,in:Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            .keySpot("monitor." + title,round:10) { byMemory = memory }
    }

    private func appRow(_ app:SystemLoad.App) -> some View {
        let volume = Double(ProcessInfo.processInfo.physicalMemory)
        let share = byMemory ? Double(app.memory) / max(1,volume) : app.processor
        let value = byMemory ? ByteCountFormatter.string(fromByteCount:Int64(clamping:app.memory), countStyle:.memory)
                              : (app.processor > 0 && app.processor < 0.01 ? "<1%" : SystemLoad.percent(app.processor))
        return HStack(spacing:7) {
            MonitorIcon(path:app.path)
            Text(app.name).lineLimit(1).truncationMode(.tail)
            Spacer(minLength:0)
            GeometryReader { g in
                Capsule().fill(.white.opacity(0.09)).overlay(alignment:.leading) {
                    Capsule().fill(tint).frame(width:g.size.width * min(1,max(0,share)))
                }
            }.frame(width:47,height:4)
            Text(value).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                .frame(width:byMemory ? 72:42,alignment:.trailing)
        }.font(.system(size:11.5,weight:.medium)).frame(height:22)
            .accessibilityElement(children:.combine).help(app.name + " · " + value)
    }

    private func network(down:Bool) -> some View {
        let key: KeyPath<SystemLoad.Network,Double> = down ? \.download : \.upload
        let color = down ? obGreen : obBlue
        let rates = monitor.history.reversed().prefix { $0.network != nil }.reversed().compactMap { $0.network?[keyPath:key] }
        let maxRate = max(rates.max() ?? 0, 1024)
        let current = load?.network?[keyPath:key]
        return VStack(alignment:.leading,spacing:4) {
            HStack(spacing:5) {
                Image(systemName:down ? "arrow.down.circle.fill":"arrow.up.circle.fill").foregroundStyle(color)
                Text(down ? tr("Отримання","Download","Приём") : tr("Вивантаження","Upload","Отдача"))
                    .foregroundStyle(.white.opacity(0.72))
            }.font(.system(size:11,weight:.semibold))
            Text(current.map(Self.rate) ?? "—")
                .font(.system(size:19,weight:.semibold,design:.rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.74)
        }.padding(.horizontal,12).padding(.top,9)
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            .background(alignment:.bottom) {
                Trend(points:rates.map { $0 / maxRate },tint:color).frame(height:25)
            }
            .tile().clipShape(.rect(cornerRadius:14)).accessibilityElement(children:.combine)
    }

    private static func rate(_ speed: Double) -> String {
        guard speed.isFinite, speed >= 0 else { return "—" }
        let units = [tr("Б/с","B/s","Б/с"),tr("КБ/с","KB/s","КБ/с"),tr("МБ/с","MB/s","МБ/с"),tr("ГБ/с","GB/s","ГБ/с")]
        var index = 0, amount = speed
        while amount >= 1000 && index < units.count-1 { amount /= 1000; index += 1 }
        let digits = amount < 100 && index > 0 ? 1:0
        return amount.formatted(.number.precision(.fractionLength(0...digits)).locale(AppLanguage.current.locale)) + " " + units[index]
    }
}

private struct MonitorIcon: View {
    let path: String
    @State private var image:NSImage?
    var body: some View {
        Group {
            if let image { Image(nsImage:image).resizable().scaledToFit() }
            else { Image(systemName:"app").foregroundStyle(.secondary) }
        }.frame(width:19,height:19).accessibilityHidden(true)
            .task(id:path) { image = path.isEmpty ? nil:NSWorkspace.shared.icon(forFile:path) }
    }
}
