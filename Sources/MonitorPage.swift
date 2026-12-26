import SwiftUI

let obGreen = Color(red: 0.55, green: 0.87, blue: 0.62)
let obAmber = Color(red: 1, green: 0.76, blue: 0.40)

/// How the numbers look in words and colors, the same way on the page and in the menu bar.
extension SystemLoad {
    enum Level { case calm, raised, high }

    var processorLevel: Level { processor >= 0.9 ? .high : processor >= 0.7 ? .raised : .calm }
    var memoryLevel: Level { pressure == .critical ? .high : pressure == .warning ? .raised : .calm }
    var temperatureLevel: Level { (temperature ?? 0) >= 90 ? .high : (temperature ?? 0) >= 75 ? .raised : .calm }

    static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }
    var degrees: String { temperature.map { "\(Int($0.rounded()))°" } ?? "—" }

    static func gigabytes(_ bytes: UInt64) -> String {
        (Double(bytes) / 1_073_741_824).formatted(.number.precision(.fractionLength(0...1)).locale(AppLanguage.current.locale))
    }
}

extension SystemLoad.Level {
    func color(_ calm: Color) -> Color {
        switch self {
        case .calm: calm
        case .raised: obAmber
        case .high: obCoral
        }
    }
}

/// The monitor on top and the hidden menu bar icons below it.
struct MonitorPage: View {
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var tray: MenuBarIcons
    @ObservedObject var hub: Hub

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button(action:hub.toggleMonitorPro) {
                    processor.overlay(alignment:.topTrailing) {
                        Text("Pro").font(.system(size:10,weight:.bold,design:.rounded))
                            .foregroundStyle(obLilac).padding(.horizontal,6).frame(height:17)
                            .background(obLilac.opacity(0.16),in:Capsule()).padding(7)
                    }
                }
                .buttonStyle(SoftAction()).accessibilityLabel("Monitor Pro")
                .help(tr("Навантаження програм і мережа","App usage and network","Нагрузка приложений и сеть"))
                .keySpot("monitor.pro", first:true, round:14, act:hub.toggleMonitorPro)
                memory
                temperature
            }.frame(height: 100)
            TrayStrip(tray: tray, hub: hub).frame(height: 64)
        }
        .frame(width: 466, height: SectionID.monitor.contentHeight)
    }

    private var load: SystemLoad? { monitor.load }

    private var processor: some View {
        MonitorCard(symbol: "cpu", title: tr("Процесор", "Processor"),
                    value: load.map { SystemLoad.percent($0.processor) } ?? "—",
                    note: load?.busiest.map { "\($0.name) \(SystemLoad.percent($0.processor))" } ?? " ",
                    tint: (load?.processorLevel ?? .calm).color(obLilac), points: monitor.history.map(\.processor))
            .help(tr("Унизу програма, яка навантажує процесор найбільше", "The app below uses the processor most"))
    }

    private var memory: some View {
        let total = SystemLoad.gigabytes(ProcessInfo.processInfo.physicalMemory)
        let used = SystemLoad.gigabytes(load?.usedMemory ?? 0)
        return MonitorCard(symbol: "memorychip", title: tr("Пам’ять", "Memory"),
                           value: load.map { SystemLoad.percent($0.memory) } ?? "—",
                           note: load == nil ? " " : tr("\(used) із \(total) ГБ", "\(used) of \(total) GB", "\(used) из \(total) ГБ"),
                           tint: (load?.memoryLevel ?? .calm).color(obBlue), points: monitor.history.map(\.memory))
            .help(tr("Колір змінюється, коли macOS справді бракує пам’яті", "The color changes when macOS really runs short of memory"))
    }

    private var temperature: some View {
        let words = switch load?.temperature == nil ? nil : load?.temperatureLevel {
        case .calm: (load?.temperature ?? 0) < 60 ? tr("Прохолодно", "Cool") : tr("Тепло", "Warm")
        case .raised: tr("Гаряче", "Hot")
        case .high: tr("Дуже гаряче", "Very hot")
        case nil: tr("Немає даних", "Not available")
        }
        return MonitorCard(symbol: "thermometer.medium", title: tr("Температура", "Temperature"),
                           value: load?.degrees ?? "—", note: load == nil ? " " : words,
                           tint: (load?.temperatureLevel ?? .calm).color(obGreen),
                           points: monitor.history.map { (($0.temperature ?? 20) - 20) / 85 })
    }
}

private struct MonitorCard: View {
    let symbol, title, value, note: String
    let tint: Color
    let points: [Double]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: symbol).symbolRenderingMode(.monochrome).foregroundStyle(tint)
                Text(title).foregroundStyle(.white.opacity(0.72))
            }.font(.system(size: 11, weight: .semibold))
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value).font(.system(size: 25, weight: .semibold, design: .rounded)).monospacedDigit()
                Spacer(minLength: 0)
            }.padding(.top, 2)
            Text(note).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.74))
                .lineLimit(1).truncationMode(.middle)
        }
        .padding(.horizontal, 12).padding(.top, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(alignment: .bottom) { Trend(points: points, tint: tint).frame(height: 30) }
        .tile()
        .clipShape(.rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

/// The last minute as a soft line along the bottom edge of the card.
struct Trend: View {
    let points: [Double]
    let tint: Color
    /// Home is open for a moment only. There the line begins level and doesn't wait for a whole minute.
    var level = false

    var body: some View {
        Canvas { context, size in
            guard points.count > (level ? 0 : 1) else { return }
            let step = size.width / CGFloat(SystemMonitor.samples - 1)
            var spots = points.enumerated().map { index, value in
                CGPoint(x: size.width - CGFloat(points.count - 1 - index) * step,
                        y: 2 + (size.height - 3) * (1 - min(1, max(0, value))))
            }
            if level { spots.insert(CGPoint(x: 0, y: spots[0].y), at: 0) }
            var line = Path()
            line.move(to: spots[0])
            for (a, b) in zip(spots, spots.dropFirst()) {
                let middle = (a.x + b.x) / 2
                line.addCurve(to: b, control1: CGPoint(x: middle, y: a.y), control2: CGPoint(x: middle, y: b.y))
            }
            var area = line
            area.addLine(to: CGPoint(x: spots.last!.x, y: size.height))
            area.addLine(to: CGPoint(x: spots[0].x, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(Gradient(colors: [tint.opacity(0.34), tint.opacity(0.03)]),
                                                     startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(line, with: .color(tint.opacity(0.9)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }.accessibilityHidden(true)
    }
}

/// The icons that Notchly hid from the menu bar, ready to be opened from here.
private struct TrayStrip: View {
    @ObservedObject var tray: MenuBarIcons
    @ObservedObject var hub: Hub
    @State private var popup = false
    @State private var holding = false

    /// The panel counts these messages. The content of a popover doesn't always say that it is gone, its button does.
    private func hold(_ on: Bool) {
        guard on != holding else { return }
        holding = on
        NotificationCenter.default.post(name: .init("NotchlyHold"), object: on)
    }

    var body: some View {
        let hides = hub.options.menuBar.hidesIcons
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: "menubar.rectangle").foregroundStyle(obLilac)
                Text(tr("Значки рядка меню", "Menu bar icons")).foregroundStyle(.white.opacity(0.72))
                if hides, let warning = tray.visibility.warning, !tray.hiddenIcons.isEmpty {
                    Image(systemName: "info.circle").foregroundStyle(obAmber).help(warning).accessibilityLabel(warning)
                }
                Spacer(minLength: 4)
                if hides {
                    SmallButton(title: tr("Сховані", "Hidden"), symbol: "chevron.down", bright: true) { popup = true }
                        .popover(isPresented: $popup) {
                            MenuBarPopup(tray: tray, hub: hub) { popup = false }
                        }
                        .onChange(of: popup) { _, shown in hold(shown) }
                        .onDisappear { popup = false; hold(false) }
                    SmallButton(title: tr("Вибрати", "Choose"), symbol: "slider.horizontal.3", bright: false) {
                        hub.settingsPage = .menuBar
                        hub.openSettings()
                    }
                }
                SmallButton(title: hides ? tr("Вимкнути", "Disable") : tr("Сховати", "Hide"),
                            symbol: hides ? "eye" : "eye.slash", bright: !hides) { hub.options.menuBar.hidesIcons.toggle() }
            }.font(.system(size: 11, weight: .semibold)).frame(height: 21)
            Group {
                if !hides {
                    note(tr("Сховай значки, і вони переїдуть сюди. Годинник і Центр керування лишаться вгорі.",
                            "Hide the icons and they move here. The clock and Control Center stay at the top."))
                } else if !tray.allowed {
                    HStack(spacing: 10) {
                        note(tr("Щоб вибрати значки, надай «Універсальний доступ».",
                                "Allow Accessibility to choose menu bar icons."))
                        Spacer(minLength: 0)
                        SmallButton(title: tr("Дозволити", "Allow"), bright: true, action: { tray.ask() })
                    }
                } else if tray.missingDivider {
                    HStack(spacing: 10) {
                        note(tr("Не вдалося знайти розділювач.", "Couldn’t locate the divider."))
                        Spacer(minLength: 0)
                        SmallButton(title: tr("Відновити", "Restore"), bright: true, action: tray.restoreDivider)
                    }
                } else if let warning = tray.visibility.warning, tray.hiddenIcons.isEmpty {
                    note(warning)
                } else if tray.icons != nil {
                    if tray.hiddenIcons.isEmpty { note(tr("Схованих значків немає.", "There are no hidden icons.")) }
                    else { row(tray.hiddenIcons) }
                } else {
                    note(tr("Шукаємо значки…", "Finding icons…"))
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 5)
        .tile()
        .onAppear { tray.refresh() }
    }

    private func row(_ icons: [MenuBarIcons.Icon]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(icons) { icon in
                    Button { tray.open(icon) } label: {
                        Image(nsImage: icon.image).resizable().interpolation(.high).frame(width: 30, height: 30)
                    }.buttonStyle(SoftAction()).help(icon.name).accessibilityLabel(icon.name).keySpot("tray:" + icon.id, round: 8) { tray.open(icon) }
                        .contextMenu {
                            if tray.modern {
                                Button(tr("Залишити в рядку меню", "Keep in menu bar")) { tray.setHidden(icon, false) }
                            } else {
                                Button(tr("Додати ярлик у рядок меню", "Add menu bar shortcut")) { tray.togglePin(icon) }
                            }
                        }
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.white.opacity(0.74))
            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
    }
}

/// A capsule that is easy to hit: the clicks count a little around it too.
private struct SmallButton: View {
    let title: String
    var symbol: String?
    let bright: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.system(size: 9.5, weight: .semibold)) }
                Text(title)
            }
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(bright ? .black : .white)
            .padding(.horizontal, 10).frame(height: 21)
            .background(bright ? AnyShapeStyle(obLilac) : AnyShapeStyle(.white.opacity(0.13)), in: Capsule())
            .padding(5)
        }.buttonStyle(SoftAction()).padding(-5).fixedSize().keySpot("tray." + title, first: true, round: 11, act: action)
    }
}
