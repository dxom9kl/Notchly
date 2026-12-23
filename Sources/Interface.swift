import AppKit
import SwiftUI
import ServiceManagement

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
                .scaleEffect(configuration.isPressed ? 0.93 : 1)
                .animation(.spring(response: 0.24, dampingFraction: 0.58), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: hovered)
                .onHover { hovered = $0 }
        }
    }
}

@MainActor
final class Hub: ObservableObject {
    @Published var language = AppLanguage.current {
        didSet { AppLanguage.current = language }
    }
    @Published var options = PanelOptions.load() {
        didSet { options.save(changesFrom: oldValue) }
    }
    @Published private(set) var clockPhoto = UserDefaults.standard.data(forKey: ClockPhoto.key).flatMap(NSImage.init(data:))
    @Published var open = false { didSet { follow() } }
    /// The news on the screen, if there is any.
    @Published var card: NotchCard?
    @Published var pinned = false
    /// Whether the panel hangs over a window of an app and not over the desktop.
    @Published var overWindow = false
    @Published var dropping = false
    @Published private(set) var page = SectionID(rawValue: UserDefaults.standard.string(forKey:"lastTab") ?? "") ?? .overview {
        didSet {
            UserDefaults.standard.set(page.rawValue,forKey:"lastTab")
            follow()
        }
    }
    /// What works only for one page. The pages can't tell by themselves: while they change, both are there.
    private func follow() {
        monitor.onPage = open && page == .monitor
        agents.onPage = open && page == .agents
        if page != .apps { apps.choosing = false }
    }
    @Published var cameraWidth: CGFloat = 179
    @Published var cameraHeight: CGFloat = 32
    @Published var shortcut = false
    @Published var settingsPage = SettingsPage.appearance
    @Published var collapsedWidth: CGFloat = 281
    let player = Player()
    let shelf = Shelf()
    let airpods = AirPods()
    let power = Power()
    let downloads = Downloads()
    let clipboard = Clipboard()
    let apps = AppCatalog()
    let monitor = SystemMonitor()
    let tray = MenuBarIcons()
    let agents = Agents()
    let volume = Volume()
    let words = SongWords()
    var close: () -> Void = {}
    /// Tells the window how big the panel is going to be.
    var beforeResize: (CGSize) -> Void = { _ in }
    /// Whether the player shows lyrics beside it.
    @Published private(set) var lyrics = UserDefaults.standard.bool(forKey: "lyrics")
    var openSettings: () -> Void = {}
    var showCard: (NotchCard) -> Void = { _ in }
    var largeSize: CGSize { largeSize(of: page) }
    private func largeSize(of page: SectionID, lyrics: Bool? = nil) -> CGSize {
        options.appearance.size(around: contentHeight(of: page, lyrics: lyrics))
    }
    /// The player gets higher for the lyrics.
    func contentHeight(of page: SectionID, lyrics: Bool? = nil) -> CGFloat {
        page == .music && lyrics ?? self.lyrics ? SectionID.tall : page.contentHeight
    }
    var showsMusic: Bool { options.compact.music && player.isPlaying }
    var showsDownloads: Bool { options.compact.downloads && !downloads.items.isEmpty }
    var smallSize: CGSize { .init(width: collapsedWidth, height: cameraHeight) }
    var cardSize: CGSize { size(of: card) }
    func size(of card: NotchCard?) -> CGSize {
        let scale = options.appearance.scale
        if card?.isSlim == true { return .init(width: max(collapsedWidth, cameraWidth + 2 * VolumeStrip.side), height: cameraHeight) }
        return .init(width: max(collapsedWidth, (ChargeCard.size.width * scale).rounded()),
                     height: cameraHeight + (ChargeCard.size.height * scale).rounded())
    }
    /// The size of what the notch shows now.
    var size: CGSize { open ? largeSize : card == nil ? smallSize : cardSize }

    /// Pages come from the side where their button is.
    private(set) var forward = true

    func go(_ next: SectionID) {
        guard next != page else { return }
        beforeResize(largeSize(of: next))
        let order = SectionID.allCases
        forward = order.firstIndex(of: next)! > order.firstIndex(of: page)!
        page = next
    }
    func toggleLyrics() {
        beforeResize(largeSize(of: page, lyrics: !lyrics))
        lyrics.toggle()
        UserDefaults.standard.set(lyrics, forKey: "lyrics")
    }
    /// Selects the new photo. Without one, the clock returns to its default look.
    func setClockPhoto(_ data: Data?) {
        let image = data.flatMap(NSImage.init(data:))
        UserDefaults.standard.set(image == nil ? nil : data, forKey: ClockPhoto.key)
        clockPhoto = image
        var home = options.home
        home.clock = image == nil ? PanelOptions.Home().clock : .photo
        // Faces are usually in the upper part of a tall photo.
        if let size = image?.size { home.photoPosition = size.height > size.width ? 25 : 50 }
        options.home = home
    }
}

// The top lip meets the edge of the display tangentially.
struct Island: Shape {
    var radius: CGFloat
    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height, ear = min(12, h / 4), b = min(radius, h - ear)
        return Path { p in
            p.move(to: .zero)
            p.addCurve(to: CGPoint(x: ear, y: ear), control1: CGPoint(x: ear*0.56, y: 0),
                       control2: CGPoint(x: ear, y: ear*0.44))
            p.addLine(to: CGPoint(x: ear, y: h-b))
            p.addCurve(to: CGPoint(x: ear+b, y: h), control1: CGPoint(x: ear, y: h-b*0.33),
                       control2: CGPoint(x: ear+b*0.33, y: h))
            p.addLine(to: CGPoint(x: w-ear-b, y: h))
            p.addCurve(to: CGPoint(x: w-ear, y: h-b), control1: CGPoint(x: w-ear-b*0.33, y: h),
                       control2: CGPoint(x: w-ear, y: h-b*0.33))
            p.addLine(to: CGPoint(x: w-ear, y: ear))
            p.addCurve(to: CGPoint(x: w, y: 0), control1: CGPoint(x: w-ear, y: ear*0.44),
                       control2: CGPoint(x: w-ear*0.56, y: 0))
            p.closeSubpath()
        }
    }
}

/// What the panel is made of. The upper strip always blends into the physical camera cutout.
struct PanelFill: View {
    let appearance: PanelOptions.Appearance
    /// The closed notch is black like the camera.
    var closed = false
    /// A window can be white and full of text, so the glass over it is a little darker than over the desktop.
    var overWindow = false
    var still = false
    @Environment(\.accessibilityReduceTransparency) private var plain

    var body: some View {
        let glass = appearance.isGlass && !plain, outline = Island(radius: appearance.corner * appearance.scale)
        ZStack {
            if glass, !closed {
                // The glass comes and goes under black, because half of it would show what is behind without the blur.
                Color.clear.liquidGlass(in: outline, clear: true)
                    .transition(.asymmetric(insertion: .identity, removal: still ? .identity : .opacity.animation(.linear(duration: 0.04).delay(0.2))))
                GlassRim(shape: outline, line: 2).mask(LinearGradient(colors: [.clear, .black], startPoint: .init(x: 0.5, y: 0.2), endPoint: .bottom)).transition(.opacity)
            }
            LinearGradient(gradient: glass ? shade : Gradient(stops: [.init(color: .black, location: 0.2), .init(color: .black.opacity(appearance.opacity / 100), location: 0.54)]),
                           startPoint: .top, endPoint: .bottom)
            Color.black.animation(still ? nil : closed ? .easeOut(duration: 0.1) : .easeOut(duration: 0.34).delay(0.1)) { $0.opacity(closed ? 1 : 0) }
        }
    }

    /// Black where the camera is, almost nothing at the lower edge and no visible border in between.
    private var shade: Gradient {
        // Whoever wants no shade at all gets none.
        let floor = min(0.85, (appearance.shade + (overWindow && appearance.shade > 0 ? 25 : 0)) / 100)
        return Gradient(stops: (0...8).map { step in
            let way = Double(step) / 8, soft = way * way * (3 - 2 * way)
            return .init(color: .black.opacity(1 - (1 - floor) * soft), location: 0.2 + 0.8 * way)
        })
    }
}

/// How the panel moves. The window around it has to know how long that takes and how far a spring swings.
enum Motion {
    static let opening = Animation.spring(response: 0.44, dampingFraction: 0.77)
    static let closing = Animation.spring(response: 0.36, dampingFraction: 0.93)
    static let page = Animation.spring(response: 0.36, dampingFraction: 0.84)
    /// After this time nothing moves visibly any more.
    static let settled = 0.44
    /// Room for the swing, in points.
    static let swing: CGFloat = 12
}

/// Pages and cards come out of a blur, like something that gets into focus.
private struct Focus: Transition {
    var from = CGSize.zero, to = CGSize.zero
    var scale = 0.94

    func body(content: Content, phase: TransitionPhase) -> some View {
        content.blur(radius: phase.isIdentity ? 0 : 9).scaleEffect(phase.isIdentity ? 1 : scale, anchor: .top)
            .offset(phase == .willAppear ? from : phase == .didDisappear ? to : .zero).opacity(phase.isIdentity ? 1 : 0)
    }
}

struct IslandRoot: View {
    @ObservedObject var hub: Hub
    @Environment(\.accessibilityReduceMotion) var systemLowMotion
    private var lowMotion: Bool { systemLowMotion || !hub.options.behavior.animations }
    private var pageFade: AnyTransition {
        guard !lowMotion else { return .identity }
        let way: CGFloat = hub.forward ? 26 : -26
        return .asymmetric(insertion: AnyTransition(Focus(from: CGSize(width: way, height: 0), scale: 0.98)).animation(Motion.page.delay(0.05)),
                           removal: AnyTransition(Focus(scale: 1)).animation(.easeOut(duration: 0.12)))
    }
    private var contentFade: AnyTransition {
        lowMotion ? .identity : .asymmetric(insertion: AnyTransition(Focus(from: CGSize(width: 0, height: -10), scale: 0.9)).animation(.spring(response: 0.4, dampingFraction: 0.86).delay(0.05)),
                                            removal: AnyTransition(Focus(scale: 0.93)).animation(.easeOut(duration: 0.11)))
    }

    var body: some View {
        let size = hub.size
        let closed = !hub.open && hub.card?.isSlim != false
        ZStack(alignment: .top) {
            PanelFill(appearance: hub.options.appearance, closed: closed, overWindow: hub.overWindow, still: lowMotion)
            if hub.open {
                VStack(spacing: 0) {
                    NavStrip(hub: hub, shelf: hub.shelf, downloads: hub.downloads, agents: hub.agents)
                        .frame(width: 466, height: SectionID.headerHeight)
                        .animation(lowMotion ? nil : Motion.page, value: hub.page)
                    ZStack(alignment: .top) {
                        Group {
                            switch hub.page {
                            case .overview: Overview(hub: hub)
                            case .shelf: ShelfPage(shelf: hub.shelf, downloads: hub.downloads)
                            case .music: PlayerPage(player: hub.player, hub: hub)
                            case .monitor: MonitorPage(monitor: hub.monitor, tray: hub.tray, hub: hub)
                            case .agents: AgentsPage(agents: hub.agents, hub: hub)
                            case .clipboard: ClipboardPage(clipboard: hub.clipboard)
                            case .apps: AppsPage(catalog: hub.apps, hub: hub)
                            case .prefs: PrefsPage(hub: hub)
                            }
                        }
                        .frame(width: 466, height: hub.contentHeight(of: hub.page))
                        .legible(on: hub.options.appearance.isGlass)
                        .id(hub.page)
                        .transition(pageFade)
                        if hub.dropping {
                            Color.black
                            VStack(spacing: 7) {
                                Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 30, weight: .medium)).foregroundStyle(obLilac)
                                Text(tr("Відпусти, щоб додати на полицю", "Drop to add to Files")).font(.system(size: 17, weight: .medium))
                            }.frame(maxHeight: .infinity)
                        }
                    }.frame(width: 466, height: hub.contentHeight(of: hub.page), alignment: .top)
                }.id(hub.language)
                    .frame(width: SectionID.width, height: SectionID.height(around: hub.contentHeight(of: hub.page)), alignment: .top)
                    .scaleEffect(hub.options.appearance.scale, anchor: .top)
                    .frame(width: hub.largeSize.width, height: hub.largeSize.height, alignment: .top)
                    .transition(contentFade)
            } else if case .volume(let level) = hub.card {
                VolumeStrip(level: level, camera: hub.cameraWidth)
                    .frame(width: hub.cardSize.width, height: hub.cardSize.height)
                    .transition(lowMotion ? .identity : AnyTransition(.blurReplace))
            } else if let card = hub.card {
                NotchCardView(card: card, still: lowMotion)
                    .id(card.kind)
                    .scaleEffect(hub.options.appearance.scale, anchor: .top)
                    .frame(width: hub.cardSize.width, height: hub.cardSize.height - hub.cameraHeight, alignment: .top)
                    .padding(.top, hub.cameraHeight)
                    .legible(on: hub.options.appearance.isGlass)
                    .transition(contentFade)
            } else {
                CompactStrip(hub: hub, player: hub.player, shelf: hub.shelf, airpods: hub.airpods, downloads: hub.downloads)
                    .frame(width: hub.smallSize.width, height: hub.smallSize.height)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipShape(Island(radius: closed ? 14 : hub.options.appearance.corner * hub.options.appearance.scale))
        .animation(lowMotion ? nil : Motion.page, value: hub.page)
        .animation(lowMotion ? nil : Motion.page, value: hub.lyrics)
        .animation(lowMotion ? nil : hub.open ? Motion.opening : Motion.closing, value: hub.open)
        .animation(lowMotion ? nil : hub.card == nil ? Motion.closing : Motion.opening, value: hub.card?.kind)
        .animation(lowMotion ? nil : Motion.opening, value: hub.collapsedWidth)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white).tint(obLilac)
        .environment(\.locale, hub.language.locale)
        .environment(\.tileLook, !hub.options.appearance.isGlass ? .black : hub.overWindow ? .shaded : .clear)
        .preferredColorScheme(.dark)
    }
}

struct NotchlyMark: View {
    static let artwork = Bundle.main.url(forResource: "NotchlyMark", withExtension: "png")
        .flatMap(NSImage.init(contentsOf:)) ?? NSApp.applicationIconImage!
    let side: CGFloat

    var body: some View {
        Image(nsImage: Self.artwork).resizable().interpolation(.high)
            .frame(width: side, height: side).accessibilityHidden(true)
    }
}

struct CompactStrip: View {
    @ObservedObject var hub: Hub
    @ObservedObject var player: Player
    @ObservedObject var shelf: Shelf
    @ObservedObject var airpods: AirPods
    @ObservedObject var downloads: Downloads
    var body: some View {
        let width = max(0,(hub.collapsedWidth - hub.cameraWidth - 20) / 2)
        let playing = hub.options.compact.music && player.isPlaying
        let downloading = hub.showsDownloads
        let charge = airpods.pair?.charge
        HStack(spacing: 0) {
            if width >= 24 {
                Group {
                    if playing, let art = player.picture {
                        Image(nsImage: art).resizable().scaledToFill().frame(width: 22,height: 22).clipShape(.rect(cornerRadius: 6))
                            .id(ObjectIdentifier(art)).transition(.blurReplace)
                    } else if playing {
                        Image(systemName: "music.note").foregroundStyle(obLilac)
                    } else if downloading {
                        DownloadRing(share: downloads.share, side: 20)
                    } else if airpods.pair != nil {
                        Hamster(side: min(24, hub.cameraHeight - 3), headphones: true, asleep: charge?.isLow == true, headOnly: true)
                    } else {
                        NotchlyMark(side: min(22, hub.cameraHeight - 3))
                    }
                }.frame(width: width)
                Color.clear.frame(width: hub.cameraWidth)
                Group {
                    if downloading && playing {
                        // The music keeps its cover, the download takes the place of the wave.
                        DownloadRing(share: downloads.share, side: 19)
                    } else if downloading {
                        Text(downloads.share.map(SystemLoad.percent) ?? FileIcon.size(downloads.items.reduce(0) { $0 + $1.done }))
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(obBlue).lineLimit(1).minimumScaleFactor(0.7).padding(.trailing, 4)
                    } else if playing {
                        SoundWave(moves: hub.options.compact.wave).accessibilityHidden(true)
                    } else if let charge, let level = charge.lowest {
                        Text(verbatim: "\(level)%").font(.system(size: 11.5, weight: .semibold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(charge.isLow ? obCoral : obLilac)
                            .accessibilityLabel("\(airpods.pair?.model.rawValue ?? ""): \(level)%")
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

struct NavStrip: View {
    @ObservedObject var hub: Hub
    @ObservedObject var shelf: Shelf
    @ObservedObject var downloads: Downloads
    @ObservedObject var agents: Agents
    var preview = false
    @State private var hovered: String?
    @Namespace private var space

    var body: some View {
        // Keep both groups outside the physical camera, even at a scaled resolution.
        let gap = hub.cameraWidth / hub.options.appearance.scale
        let side = (466 - gap) / 2
        let page = preview ? SectionID.overview : hub.page
        // Whoever has no AI agents doesn't need their page.
        let tools = [SectionID.monitor, .agents, .clipboard, .apps].filter { $0 != .agents || !agents.shown.isEmpty || page == .agents }
        let hit = min(28, floor(side / CGFloat(tools.count + 2)))
        HStack(spacing: 0) {
            HStack(spacing: 1) {
                ForEach([SectionID.overview, .shelf, .music], id: \.self) { item in
                    let selected = item == page
                    // The click targets stay put even when the selected page changes.
                    let showName = side >= 191 || (side >= 142 && item != .music)
                    let labelWidth: CGFloat = side >= 191 ? 63 : 58
                    nav(item.glyph, item.title, on: selected, width: showName ? labelWidth : min(24, (side - 2) / 3),
                        label: showName, marked: item == .shelf && shelf.count > 0) { hub.go(item) }
                }
            }.frame(width: side, alignment: .leading)
            Color.clear.frame(width: gap)
            HStack(spacing: 0) {
                ForEach(tools, id: \.self) { item in
                    nav(item.glyph, item.title, on: page == item, width: hit) { hub.go(item) }
                }
                nav("pin.fill", hub.pinned ? tr("Відкріпити", "Unpin") : tr("Закріпити", "Pin"),
                    on: hub.pinned, width: hit) { hub.pinned.toggle() }
                nav(SectionID.prefs.glyph, SectionID.prefs.title, on: page == .prefs, width: hit) { hub.go(.prefs) }
            }.frame(width: side, alignment: .trailing)
        }
    }

    private func nav(_ symbol: String, _ text: String, on: Bool = false, width: CGFloat,
                     label: Bool = false, marked: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if symbol == SectionID.shelf.glyph, !preview, hub.showsDownloads {
                    DownloadRing(share: downloads.share, side: 13, line: 2.2, arrow: false)
                } else {
                    Image(systemName: symbol).font(.system(size: label ? 10.5 : 12, weight: .semibold))
                        .overlay(alignment: .topTrailing) {
                            if marked { Circle().fill(obBlue).frame(width: 5, height: 5).offset(x: 2, y: -2) }
                        }
                }
                if label {
                    Text(text).font(.system(size: 10.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.94)
                }
            }
            .foregroundStyle(.white.opacity(on || hovered == symbol ? 1 : 0.68))
            .frame(width: width, height: 22)
            .background {
                // The mark of the open page glides from button to button.
                if on { Capsule().fill(.white.opacity(0.12)).matchedGeometryEffect(id: symbol == "pin.fill" ? "pin" : "page", in: space) }
                else if hovered == symbol { Capsule().fill(.white.opacity(0.08)) }
            }
            .frame(height: 30).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .onHover { hovered = $0 ? symbol : nil }.help(text).accessibilityLabel(text)
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct Overview: View {
    @ObservedObject var hub: Hub
    var body: some View {
        HStack(spacing: 12) {
            PlayerCard(player: hub.player) { hub.go(.music) }
            HomeApps(hub: hub, catalog: hub.apps).frame(maxWidth: .infinity)
            Button { AppCatalog.open("/System/Applications/Calendar.app") } label: { HomeClock(options: hub.options.home, photo: hub.clockPhoto) }
                .buttonStyle(SoftAction()).help(tr("Відкрити календар", "Open calendar"))
        }
    }
}

struct VersionBadge: View {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    var body: some View {
        Text(verbatim: Self.version)
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .lineLimit(1).minimumScaleFactor(0.85)
            .foregroundStyle(obLilac)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(obLilac.opacity(0.16), in: Capsule())
            .accessibilityLabel(tr("Версія ", "Version ") + Self.version)
    }
}

private struct PrefsPage: View {
    @ObservedObject var hub: Hub
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError = false

    var body: some View {
        HStack(spacing: 27) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    NotchlyMark(side: 36).frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Notchly").font(.system(size: 18, weight: .semibold))
                        HStack(spacing: 5) {
                            Text("by xom9k").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                            VersionBadge()
                        }
                    }
                }
                HStack {
                    Text(tr("Панель", "Toggle panel"))
                    Spacer()
                    Text(hub.shortcut ? "⌃  ⌥  O" : tr("Рядок меню", "Menu bar")).foregroundStyle(obLilac)
                }
                HStack {
                    Text(tr("Згорнути", "Collapse"))
                    Spacer()
                    Text("Esc").foregroundStyle(obLilac)
                }
                Spacer(minLength: 0)
                Button { NSApp.terminate(nil) } label: {
                    Label(tr("Вийти з Notchly", "Quit Notchly"), systemImage: "power")
                        .frame(maxWidth: .infinity).frame(height: 28)
                        .tile(in: Capsule())
                }.buttonStyle(SoftAction())
            }.padding(.vertical, 8).frame(width: 143)
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "globe").frame(width: 18).foregroundStyle(obLilac)
                    Text(tr("Мова", "Language"))
                    Spacer(minLength: 2)
                    HStack(spacing: 0) {
                        ForEach(AppLanguage.allCases, id: \.self) { lang in
                            let on = hub.language == lang
                            Button { hub.language = lang } label: {
                                Text(lang.name).font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(on ? .black : .white.opacity(0.74))
                                    .padding(.horizontal, 10).frame(height: 23)
                                    .background(on ? Color.white : .clear, in: Capsule())
                            }.buttonStyle(SoftAction()).accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }.padding(2).tile(in: Capsule())
                }.frame(maxHeight: .infinity)
                setting(tr("Відкриття наведенням", "Open on hover"), "cursorarrow.rays", $hub.options.behavior.hover)
                setting(tr("Значки обабіч камери", "Icons beside the camera"), "macbook", $hub.options.compact.icons)
                setting(tr("Запуск під час входу", "Open at login"), "power", Binding(get: { atLogin }, set: updateLogin))
                if loginError || SMAppService.mainApp.status == .requiresApproval {
                    Button(tr("Перевір програми для входу ↗", "Check Login Items in System Settings ↗")) {
                        SMAppService.openSystemSettingsLoginItems()
                    }.buttonStyle(.plain).foregroundStyle(obLilac).font(.system(size: 11))
                }
                Button(action: hub.openSettings) {
                    HStack(spacing: 7) {
                        Image(systemName: "slider.horizontal.3")
                        Text(advancedTitle)
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .bold))
                    }
                    .font(.system(size: 12, weight: .semibold)).padding(.horizontal, 13)
                    .frame(height: 28).foregroundStyle(obLilac)
                    .background(obLilac.opacity(0.17), in: Capsule()).tile(in: Capsule())
                }.buttonStyle(SoftAction()).padding(.top, 4)
            }.toggleStyle(.switch).controlSize(.small).padding(.vertical, 8)
        }.font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10).frame(width: 466, height: SectionID.prefs.contentHeight)
    }

    private func setting(_ name: String, _ symbol: String, _ value: Binding<Bool>) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: symbol).frame(width: 18).foregroundStyle(obLilac)
                Text(name)
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity).contentShape(Rectangle())
            // The words work too, not only the switch.
            .onTapGesture { value.wrappedValue.toggle() }.accessibilityHidden(true)
            Toggle(name, isOn: value).labelsHidden().accessibilityLabel(name)
        }.frame(maxHeight: .infinity)
    }

    private func updateLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            loginError = false
        } catch { loginError = true }
        atLogin = SMAppService.mainApp.status == .enabled
    }
}
