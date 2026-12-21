import AppKit
import SwiftUI
import ServiceManagement

let obSurface = Color(red: 24/255, green: 24/255, blue: 28/255).opacity(0.79)
let obLilac = Color(red: 185/255, green: 162/255, blue: 1)
let obBlue = Color(red: 130/255, green: 192/255, blue: 1)

struct SoftAction: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        SoftLabel(configuration: configuration)
            .opacity(enabled ? 1 : 0.39)
    }
    private struct SoftLabel: View {
        var configuration: ButtonStyleConfiguration
        @State var hovered = false
        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .brightness(hovered ? 0.09 : 0)
                .scaleEffect(configuration.isPressed ? 0.95 : 1)
                .animation(.easeOut(duration: 0.13), value: configuration.isPressed)
                .onHover { hovered = $0 }
        }
    }
}

enum SectionID: String, CaseIterable {
    case overview = "Огляд", shelf = "Файли", music = "Музика", tools = "Сервіси", prefs = "Параметри"
    var glyph: String {
        switch self {
        case .overview: "house.fill"
        case .shelf: "tray.full.fill"
        case .music: "music.note"
        case .tools: "square.grid.2x2.fill"
        case .prefs: "gearshape.fill"
        }
    }
}

@MainActor
final class Hub: ObservableObject {
    @Published var open = false
    @Published var pinned = false
    @Published var dropping = false
    @Published var page = SectionID(rawValue: UserDefaults.standard.string(forKey:"lastTab") ?? "") ?? .overview {
        didSet { UserDefaults.standard.set(page.rawValue,forKey:"lastTab") }
    }
    @Published var cameraWidth: CGFloat = 179
    @Published var cameraHeight: CGFloat = 32
    @Published var shortcut = false
    @Published var collapsedWidth: CGFloat = 281
    let player = Player()
    let shelf = Shelf()
    let kit = Toolkit()
    var close: () -> Void = {}
    var header: CGFloat { max(41, cameraHeight + 9) }
    var contentHeight: CGFloat {
        switch page {
        case .music: 132
        case .overview: 150
        default: 172
        }
    }
    var largeSize: CGSize { .init(width: 510, height: header + contentHeight + 13) }
    var smallSize: CGSize { .init(width: collapsedWidth, height: cameraHeight) }

    func go(_ next: SectionID) {
        if next == .tools { kit.grid() } else if page == .tools { kit.dismiss() }
        page = next
    }
    func calendar() {
        go(.tools)
        kit.openCalendar()
    }
}

// The top lip meets the edge of the display tangentially.
private struct Island: Shape {
    var radius: CGFloat
    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height, ear = min(9, h / 4), b = min(radius, h - ear)
        return Path { p in
            p.move(to: .zero)
            p.addQuadCurve(to: CGPoint(x: ear, y: ear), control: CGPoint(x: ear, y: 0))
            p.addLine(to: CGPoint(x: ear, y: h-b))
            p.addQuadCurve(to: CGPoint(x: ear+b, y: h), control: CGPoint(x: ear, y: h))
            p.addLine(to: CGPoint(x: w-ear-b, y: h))
            p.addQuadCurve(to: CGPoint(x: w-ear, y: h-b), control: CGPoint(x: w-ear, y: h))
            p.addLine(to: CGPoint(x: w-ear, y: ear))
            p.addQuadCurve(to: CGPoint(x: w, y: 0), control: CGPoint(x: w-ear, y: 0))
            p.closeSubpath()
        }
    }
}

struct IslandRoot: View {
    @ObservedObject var hub: Hub
    @Environment(\.accessibilityReduceMotion) var lowMotion
    @Environment(\.accessibilityReduceTransparency) var solid
    var body: some View {
        let size = hub.open ? hub.largeSize : hub.smallSize
        ZStack(alignment: .top) {
            LinearGradient(colors: [.black, .black.opacity(hub.open && !solid ? 0.84 : 1),
                                     .black.opacity(hub.open && !solid ? 0.79 : 1)],
                           startPoint:.top,endPoint:.bottom)
            if hub.open {
                VStack(spacing: 0) {
                    NavStrip(hub: hub).frame(width: 466, height: hub.header)
                    ZStack {
                        Group {
                            switch hub.page {
                            case .overview: Overview(hub: hub)
                            case .shelf: ShelfPage(shelf: hub.shelf)
                            case .music: PlayerPage(player: hub.player)
                            case .tools: ToolkitPage(kit: hub.kit)
                            case .prefs: PrefsPage(hub: hub)
                            }
                        }.transition(.opacity)
                        if hub.dropping {
                            RoundedRectangle(cornerRadius: 19).fill(Color.black.opacity(0.9))
                                .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(obLilac,style: StrokeStyle(lineWidth: 2, dash: [6,5])))
                            VStack(spacing: 12) {
                                Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 42, weight: .medium)).foregroundStyle(obLilac)
                                Text("Відпусти, щоб додати на полицю").font(.system(size: 17, weight: .medium))
                            }
                        }
                    }.frame(width: 466, height: hub.contentHeight)
                        .animation(.easeOut(duration: 0.15), value: hub.page)
                }.frame(width: hub.largeSize.width, height: hub.largeSize.height, alignment: .top)
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.14).delay(lowMotion ? 0 : 0.08)), removal: .opacity.animation(.easeOut(duration: 0.09))))
            } else {
                CompactStrip(hub: hub, player: hub.player, shelf: hub.shelf)
                    .frame(width: hub.smallSize.width, height: hub.smallSize.height)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipShape(Island(radius: hub.open ? 26 : 14))
        .animation(lowMotion ? nil : .spring(response: 0.34,dampingFraction: 0.89), value: hub.open)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white).tint(obLilac)
        .environment(\.locale, Locale(identifier:"uk_UA"))
        .preferredColorScheme(.dark)
    }
}

private struct CompactStrip: View {
    @ObservedObject var hub: Hub
    @ObservedObject var player: Player
    @ObservedObject var shelf: Shelf
    var body: some View {
        let width = max(0,(hub.collapsedWidth - hub.cameraWidth - 20) / 2)
        HStack(spacing: 0) {
            if width >= 24 {
                Group {
                    if player.isPlaying, let art = player.picture {
                        Image(nsImage: art).resizable().scaledToFill().frame(width: 22,height: 22).clipShape(.rect(cornerRadius: 6))
                    } else if player.isPlaying {
                        Image(systemName: "music.note").foregroundStyle(obLilac)
                    } else {
                        Image(systemName:"sun.horizon.fill")
                            .symbolRenderingMode(.palette).foregroundStyle(obLilac, Color(red: 1,green: 0.7,blue: 0.47))
                    }
                }.frame(width: width)
                Color.clear.frame(width: hub.cameraWidth)
                Group {
                    if player.isPlaying {
                        Image(systemName: "waveform").symbolEffect(.variableColor.iterative, options:.repeating)
                            .foregroundStyle(obLilac)
                    } else if shelf.count > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "tray.fill").foregroundStyle(obBlue)
                            Text(shelf.count > 99 ? "99+" : String(shelf.count))
                        }.font(.system(size: 11,weight:.semibold))
                    } else {
                        Image(systemName: "chevron.down").font(.system(size: 11,weight:.bold)).foregroundStyle(.white.opacity(0.7))
                    }
                }.frame(width: width)
            }
        }.font(.system(size: 15, weight: .medium))
    }
}

private struct NavStrip: View {
    @ObservedObject var hub: Hub
    @State private var hovered: String?
    var body: some View {
        HStack(spacing: 3) {
            ForEach([SectionID.overview,.shelf,.music], id: \.self) { item in
                nav(item.glyph, item.rawValue, on: hub.page == item, label: hub.cameraWidth < 186) { hub.go(item) }
            }
            Spacer(minLength: min(213,hub.cameraWidth))
            nav(SectionID.tools.glyph, "Інструменти", on: hub.page == .tools) { hub.go(.tools) }
            nav("pin.fill", hub.pinned ? "Відкріпити" : "Закріпити", on: hub.pinned) { hub.pinned.toggle() }
            nav(SectionID.prefs.glyph, "Параметри", on: hub.page == .prefs) { hub.go(.prefs) }
            nav("chevron.up", "Згорнути  ⎋") { hub.close() }
        }
    }
    func nav(_ symbol: String, _ text: String, on: Bool = false, label: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 13, weight:.semibold)).frame(width: 17)
                if label && on { Text(text).font(.system(size: 11.5,weight:.semibold)).lineLimit(1) }
            }.foregroundStyle(on ? obLilac : .white.opacity(hovered == symbol ? 1 : 0.73))
                .padding(.horizontal, label && on ? 7 : 6).frame(height: 28)
                .background(on ? obLilac.opacity(0.18) : .white.opacity(hovered == symbol ? 0.12 : 0), in: Capsule())
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .onHover { hovered = $0 ? symbol : nil }.help(text).accessibilityLabel(text)
    }
}

private struct Overview: View {
    @ObservedObject var hub: Hub
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button(action: hub.calendar) { ScenicClock() }.buttonStyle(SoftAction()).help("Відкрити календар")
                PlayerCard(player: hub.player)
            }
            QuickFiles(shelf: hub.shelf) { hub.go(.shelf) }
        }
    }
}

private struct ScenicClock: View {
    private static let image = Bundle.main.url(forResource: "Dusk", withExtension: "jpg").flatMap(NSImage.init(contentsOf:))
    private static let day: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "uk_UA"); f.dateFormat = "EEEE, d MMMM"; return f
    }()
    private static let time: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "uk_UA"); f.dateFormat = "HH:mm"; return f
    }()
    var body: some View {
        TimelineView(.everyMinute) { ctx in
            let day = Self.day.string(from: ctx.date)
            ZStack(alignment: .leading) {
                if let image = Self.image { Image(nsImage: image).resizable().scaledToFill() }
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.time.string(from: ctx.date)).font(.system(size: 33,weight: .medium,design:.rounded))
                        .monospacedDigit().tracking(-1.5)
                    Text(day.prefix(1).uppercased() + day.dropFirst())
                        .font(.system(size: 11.5, weight:.medium)).foregroundStyle(.white.opacity(0.94))
                }.shadow(color: .black.opacity(0.3),radius:3,y:1).padding(.leading,13)
            }.frame(width:216,height:104)
                .clipShape(.rect(cornerRadius:18))
                .overlay(RoundedRectangle(cornerRadius:18).strokeBorder(.white.opacity(0.1), lineWidth: 0.8))
        }
    }
}

private struct QuickFiles: View {
    @ObservedObject var shelf: Shelf
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: shelf.count == 0 ? "tray.and.arrow.down.fill" : "tray.full.fill")
                    .font(.system(size:14)).foregroundStyle(obBlue).frame(width:26,height:26)
                    .background(obBlue.opacity(0.12), in: .rect(cornerRadius:10))
                Text(shelf.count == 0 ? "Перетягни файли сюди" : "На полиці · \(shelf.count)")
                    .font(.system(size:13,weight:.medium))
                Spacer()
                Image(systemName:"chevron.right").font(.system(size:11,weight:.bold)).foregroundStyle(.white.opacity(0.45))
            }.padding(.horizontal,13).frame(width:466,height:38)
                .background(obSurface,in: .rect(cornerRadius:13))
        }.buttonStyle(SoftAction())
    }
}

private struct PrefsPage: View {
    @ObservedObject var hub: Hub
    @AppStorage("hover") var hover = true
    @AppStorage("compact") var compact = true
    @State var atLogin = SMAppService.mainApp.status == .enabled
    @State var loginHint = ""
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 40,height:40)
                    VStack(alignment: .leading,spacing: 3) {
                        Text("Notchly").font(.system(size: 19,weight:.semibold))
                        Text("Версія 1.1").font(.system(size:12)).foregroundStyle(.white.opacity(0.65))
                    }
                }
                Divider()
                HStack {
                    Text("Панель")
                    Spacer()
                    Text(hub.shortcut ? "⌃  ⌥  O" : "Меню ☀").foregroundStyle(obLilac)
                }
                HStack {
                    Text("Згорнути")
                    Spacer()
                    Text("Esc").foregroundStyle(obLilac)
                }
                Spacer(minLength: 0)
                Button { NSApp.terminate(nil) } label: {
                    Label("Вийти з Notchly",systemImage:"power")
                        .frame(maxWidth:.infinity).frame(height:29)
                        .background(.white.opacity(0.08),in:.rect(cornerRadius:10))
                }.buttonStyle(SoftAction())
            }.padding(12).frame(width:166,height:172).background(obSurface,in:.rect(cornerRadius:18))
            VStack(spacing: 0) {
                setting("Відкриття наведенням", "cursorarrow.rays", $hover)
                Divider()
                setting("Значки обабіч камери", "sun.horizon.fill", $compact)
                Divider()
                setting("Запуск під час входу", "power", Binding(get:{ atLogin },set:updateLogin))
                if !loginHint.isEmpty {
                    Button(loginHint) { SMAppService.openSystemSettingsLoginItems() }
                        .buttonStyle(.plain).foregroundStyle(obLilac).font(.system(size:11))
                }
            }.toggleStyle(.switch).controlSize(.small).padding(.horizontal,13).padding(.vertical,9)
                .frame(maxWidth: .infinity, maxHeight:.infinity).background(obSurface,in:.rect(cornerRadius:18))
        }.font(.system(size:12,weight:.medium)).frame(width:466,height:172)
    }
    private func setting(_ name: String, _ symbol: String, _ value: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).frame(width: 19).foregroundStyle(obLilac)
            Text(name)
            Spacer()
            Toggle(name, isOn: value).labelsHidden().accessibilityLabel(name)
        }.frame(maxHeight:.infinity)
    }

    private func updateLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            loginHint = SMAppService.mainApp.status == .requiresApproval ? "Підтвердити в Системних параметрах ↗" : ""
        } catch { loginHint = "Перевір програми для входу в Системних параметрах ↗" }
        atLogin = SMAppService.mainApp.status == .enabled
    }
}
