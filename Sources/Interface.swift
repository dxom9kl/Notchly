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
        @Environment(\.accessibilityReduceMotion) private var reduced
        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .brightness(hovered ? 0.09 : 0)
                .scaleEffect(!reduced && configuration.isPressed ? 0.965 : 1)
                .animation(reduced ? nil : .spring(response: 0.23, dampingFraction: 0.84), value: configuration.isPressed)
                .animation(reduced ? nil : .easeOut(duration: 0.14), value: hovered)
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
        didSet {
            if options.tabs != oldValue.tabs {
                if let start = options.behavior.startPage, options.tabs.hidden.contains(start) {
                    options.behavior.startPage = nil
                }
                if !options.tabs.showPin { pinned = false }
                if options.tabs.hidden.contains(page) { go(options.tabs.start(page)) }
            }
            if options.agents.questions != oldValue.agents.questions || options.agents.showsOrigins != oldValue.agents.showsOrigins {
                if !canPreviewQuestions {
                    liveActivity.protect(enabled:options.agents.questions != .off,preview:false)
                }
                questionPolicyChanged?()
            }
            options.save(changesFrom: oldValue)
            if options.home.blocks != oldValue.home.blocks { follow() }
        }
    }
    @Published private(set) var clockPhoto = UserDefaults.standard.data(forKey: ClockPhoto.key).flatMap(NSImage.init(data:))
    @Published var open = false {
        didSet {
            follow()
            if !open { keys.rest() }
        }
    }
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
            keys.turned(to: page.rawValue)
            swipe.turned(to: page.rawValue)
        }
    }
    /// What works only for one page. The pages can't tell by themselves: while they change, both are there.
    private func follow() {
        let home = open && page == .overview
        player.visible = open && page == .music || home && homeBlocks.contains(.music)
        monitor.homeVisible = home && homeBlocks.contains(.monitor)
        monitor.onPage = open && page == .monitor
        monitor.proVisible = open && page == .monitor && monitorPro
        if !open || page != .shelf { shelf.clearFilter() }
        // Somebody has to look for the agents, also while another part stands in for them.
        agents.onPage = open && page == .agents || home && options.home.blocks.contains(.agents)
        if page != .apps { apps.choosing = false }
        // The list of devices is there for a moment, the lyrics stay until somebody closes them.
        if music == .outputs, !open || page != .music { music = Self.savedMusic }
    }
    @Published var cameraWidth: CGFloat = 179
    @Published var cameraHeight: CGFloat = 32
    @Published var shortcut = false
    /// Shortcuts that macOS didn't give to Notchly.
    @Published var refusedKeys = Set<HotKeys.Name>()
    @Published var settingsPage = SettingsPage.appearance
    @Published var collapsedWidth: CGFloat = 281
    /// The monitor updates one snapshot, even when the notch has no badges.
    var questionPolicyChanged:(()->Void)?
    let quick = QuickControls()
    var canPreviewQuestions:Bool { !quick.presenting && options.agents.questions == .preview }
    @Published var liveActivity = AgentActivity()
    var activity: AgentActivity { options.popups.agentEdge == .top ? liveActivity : AgentActivity() }
    var bottomActivity: AgentActivity { options.popups.agentEdge == .bottom ? liveActivity : AgentActivity() }
    var previewQuestion: () -> Void = {}
    let player: Player
    let shelf = Shelf()
    let airpods = AirPods()
    let power = Power()
    let downloads = Downloads()
    let clipboard: Clipboard
    let studio: StudioCenter
    private let liveWidgets:Bool
    init(monitor:Bool = true, pasteboard:NSPasteboard = .general) {
        liveWidgets = monitor
        player = Player(monitor:monitor)
        clipboard = Clipboard(board:pasteboard)
        studio = StudioCenter(pasteboard:pasteboard)
    }
    let shots = Shots()
    let pins = Pins()
    let apps = AppCatalog()
    let dock = DockStore()
    lazy var widgets = WidgetServices(live:liveWidgets)
    let monitor = SystemMonitor()
    let tray = MenuBarIcons()
    let agents = Agents()
    let relay = AgentRelay()
    let inputSafety = InputSafety()
    let volume = Volume()
    let words = SongWords()
    let sound = SoundOutputs()
    let keys = KeyPilot()
    let swipe = PageSwipe()
    var close: () -> Void = {}
    /// Tells the window how big the panel is going to be.
    var beforeResize: (CGSize) -> Void = { _ in }
    @Published private(set) var monitorPro = UserDefaults.standard.bool(forKey:"panel.monitor.pro")
    @Published private(set) var smartShelf = UserDefaults.standard.bool(forKey:"panel.shelf.smart")

    func toggleMonitorPro() {
        let next = !monitorPro
        if open && page == .monitor { prepareHeight(next ? MonitorProPage.height : SectionID.monitor.contentHeight) }
        monitorPro = next
        if liveWidgets { UserDefaults.standard.set(next, forKey:"panel.monitor.pro") }
        follow()
        keys.rest()
    }

    func toggleSmartShelf() {
        let next = !smartShelf
        if open && page == .shelf { prepareHeight(next ? ShelfPage.smartHeight : SectionID.shelf.contentHeight) }
        shelf.clearFilter()
        smartShelf = next
        if liveWidgets { UserDefaults.standard.set(next, forKey:"panel.shelf.smart") }
        keys.rest()
    }

    private func prepareHeight(_ height:CGFloat) {
        beforeResize(options.appearance.size(around:CGSize(width:SectionID.contentWidth,height:height)))
    }

    @Published private(set) var music = Hub.savedMusic { didSet { follow() } }
    private static var savedMusic: MusicView { MusicView(rawValue: UserDefaults.standard.string(forKey: "musicView") ?? "") ?? .player }
    /// How many AI agents Home has to show, at most two.
    @Published private(set) var agentCount = UserDefaults.standard.integer(forKey: "agentCount")
    /// How many devices for sound the music page lists.
    @Published private(set) var outputRows = 2
    var openSettings: () -> Void = {}
    var showAppPopup: () -> Void = {}
    var showAwake: () -> Void = {}
    var showCard: (NotchCard) -> Void = { _ in }
    var largeSize: CGSize { options.appearance.size(around: contentSize) }
    var contentSize: CGSize { contentSize(of: page) }
    private func contentSize(of page: SectionID) -> CGSize {
        switch page {
        case .overview: CGSize(width: HomeBlock.width(of: homeBlocks, agents: agentCount), height: page.contentHeight)
        case .music: CGSize(width: SectionID.contentWidth, height: music.height(rows: outputRows))
        case .monitor where monitorPro: CGSize(width: SectionID.contentWidth,height:MonitorProPage.height)
        case .shelf where smartShelf: CGSize(width: SectionID.contentWidth,height:ShelfPage.smartHeight)
        default: CGSize(width: SectionID.contentWidth, height: page.contentHeight)
        }
    }
    var homeBlocks: [HomeBlock] { options.home.blocks(withAgents: agentCount > 0) }
    /// The menu hangs below the open panel. The window needs room for both.
    var menuSize: CGSize {
        let scale = options.appearance.scale
        let slots = NavPill.pages(self).count + (options.tabs.showPin ? 1 : 0)
        let label = options.tabs.labels && !options.tabs.hidden.contains(page) ? 98 : 0
        return .init(width: (CGFloat(6 + slots * 36 + label) * scale).rounded(), height: ((NavPill.gap + NavPill.height) * scale).rounded())
    }
    var showsMusic: Bool { options.compact.music && player.showsPlayback }
    var showsDownloads: Bool { options.compact.downloads && !downloads.items.isEmpty }
    var smallSize: CGSize { .init(width: collapsedWidth, height: cameraHeight) }
    var cardSize: CGSize { size(of: card) }
    var extendedCard: Bool { card?.usesPanelSurface(options.popups) == true }
    /// The volume stays on both sides of the camera, unless an agent is there or somebody chose another look.
    func isSlim(_ card: NotchCard?, beside badges: AgentActivity? = nil) -> Bool {
        card?.kind == .volume && options.popups.illustrations && !open && !(badges ?? activity).visible
    }
    /// The page with more about the card on the screen.
    var cardPage: SectionID? { card?.cardPage }
    var extraHeight: CGFloat {
        guard open, let card else { return 0 }
        return (card.size(options.popups).height * options.appearance.scale).rounded() + 18
    }
    /// Now, or as soon as the closed notch has another width and other badges.
    func size(of card: NotchCard?, collapsed: CGFloat? = nil, beside badges: AgentActivity? = nil) -> CGSize {
        let collapsed = collapsed ?? collapsedWidth
        guard let card else { return .init(width: collapsed, height: cameraHeight) }
        if isSlim(card, beside: badges) { return .init(width: max(collapsed, cameraWidth + 2 * VolumeStrip.side), height: cameraHeight) }
        let scale = options.appearance.scale, row = card.size(options.popups)
        return .init(width: max(collapsed, (row.width * scale).rounded()),
                     height: cameraHeight + (row.height * scale).rounded())
    }
    /// The size of what the notch shows now.
    var size: CGSize { open ? largeSize : card == nil ? smallSize : cardSize }

    /// Activity works independently of which pages are in the tab bar.
    func showActivity() {
        if options.tabs.hidden.contains(.agents) {
            settingsPage = .agents
            openSettings()
        } else { go(.agents) }
    }
    /// A button that leads to a page. Without its tab the settings say where to bring it back.
    func visit(_ next: SectionID) {
        if next == .agents { return showActivity() }
        guard options.tabs.hidden.contains(next) else { return go(next) }
        settingsPage = .tabs
        openSettings()
    }

    /// Pages come from the side where their button is.
    private(set) var forward = true
    /// After a swipe they come from further away.
    private(set) var swiped = false

    func go(_ next: SectionID, swiped: Bool = false) {
        guard next != page, !options.tabs.hidden.contains(next) else { return }
        self.swiped = swiped
        beforeResize(options.appearance.size(around: contentSize(of: next)))
        let order = options.tabs.order
        forward = (order.firstIndex(of: next) ?? 0) > (order.firstIndex(of: page) ?? 0)
        page = next
    }
    /// The page beside the open one. At both ends of the menu there is none.
    func neighbor(_ step: Int) -> SectionID? {
        let pages = NavPill.pages(self)
        guard let index = pages.firstIndex(of: page) else { return step > 0 ? pages.first : pages.last }
        let place = index + step
        return pages.indices.contains(place) ? pages[place] : nil
    }
    /// One page further in the menu, and from its end back to the beginning.
    func turn(_ step: Int) {
        let pages = NavPill.pages(self)
        guard let place = pages.firstIndex(of: page) else {
            if let target = step > 0 ? pages.first : pages.last { go(target) }
            return
        }
        go(pages[(place + step + pages.count) % pages.count])
    }
    func show(_ view: MusicView) {
        guard view != music else { return }
        if view == .outputs { sound.look() }
        resize(music: view, rows: neededRows)
        if view != .outputs { UserDefaults.standard.set(view.rawValue, forKey: "musicView") }
    }
    /// The panel changes its size with these numbers. The window has to know before.
    private func resize(music view: MusicView, rows: Int) {
        if page == .music { beforeResize(options.appearance.size(around: CGSize(width: SectionID.contentWidth, height: view.height(rows: rows)))) }
        if rows != outputRows { outputRows = rows }
        if view != music { music = view }
    }
    /// One app needs no list: the player already shows it.
    private var neededRows: Int { max(1, min(MusicView.rows, max(sound.devices.count, player.playing.count > 1 ? player.playing.count : 0))) }
    func devicesChanged() {
        if music == .outputs, neededRows != outputRows { resize(music: music, rows: neededRows) }
    }
    func agentsChanged() {
        let count = min(2, agents.shown.count)
        guard count != agentCount else { return }
        if page == .overview {
            let blocks = options.home.blocks(withAgents: count > 0)
            beforeResize(options.appearance.size(around: CGSize(width: HomeBlock.width(of: blocks, agents: count), height: page.contentHeight)))
        }
        agentCount = count
        UserDefaults.standard.set(count, forKey: "agentCount")
        follow()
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

    static func shadeFloor(_ appearance: PanelOptions.Appearance, overWindow: Bool) -> Double {
        min(0.85, (appearance.shade + (overWindow && appearance.shade > 0 ? 25 : 0)) / 100)
    }

    /// Black where the camera is, almost nothing at the lower edge and no visible border in between.
    private var shade: Gradient {
        let floor = Self.shadeFloor(appearance, overWindow: overWindow)
        return Gradient(stops: (0...8).map { step in
            let way = Double(step) / 8, soft = way * way * (3 - 2 * way)
            return .init(color: .black.opacity(1 - (1 - floor) * soft), location: 0.2 + 0.8 * way)
        })
    }
}

/// How the panel moves. The window around it has to know how long that takes and how far a spring swings.
enum Motion {
    static let opening = Animation.spring(response: 0.42, dampingFraction: 0.86, blendDuration: 0.1)
    static let closing = Animation.spring(response: 0.34, dampingFraction: 0.96, blendDuration: 0.1)
    static let page = Animation.spring(response: 0.35, dampingFraction: 0.89, blendDuration: 0.08)
    static let status = Animation.smooth(duration: 0.24)
    /// After this time nothing moves visibly any more.
    static let settled = 0.44
    /// Room for the swing, in points.
    static let swing: CGFloat = 12
}

/// A short translation and fade avoid filtering a whole page of glass on every frame.
private struct Focus: Transition {
    var from = CGSize.zero, to = CGSize.zero
    var scale = 0.94

    func body(content: Content, phase: TransitionPhase) -> some View {
        content.scaleEffect(phase.isIdentity ? 1 : scale, anchor: .top)
            .offset(phase == .willAppear ? from : phase == .didDisappear ? to : .zero).opacity(phase.isIdentity ? 1 : 0)
    }
}

/// The open page goes along with two fingers a little, before it turns.
private struct SwipeShift: ViewModifier {
    @ObservedObject var swipe: PageSwipe
    let page: String
    func body(content: Content) -> some View { content.offset(x: swipe.shift.page == page ? swipe.shift.x : 0) }
}

/// When the notch is expanded the preview sits below the tabs, outside
/// PanelFill. Supply one glass surface here, never inside the Dock's lens.
struct AgentAccessorySurface: ViewModifier {
    let appearance: PanelOptions.Appearance
    let overWindow: Bool
    let enabled: Bool
    @Environment(\.accessibilityReduceTransparency) private var plain

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        if enabled && appearance.isGlass && !plain {
            let shade = PanelFill.shadeFloor(appearance, overWindow: overWindow)
            content.legible(on: true)
                .background {
                    Color.clear.liquidGlass(in: shape, clear: true)
                        .overlay { shape.fill(.black.opacity(shade)) }
                        .overlay { GlassRim(shape: shape, strength: 0.55) }
                        .allowsHitTesting(false)
                }
                .clipShape(shape)
        } else {
            content.background(.black, in: shape).clipShape(shape)
        }
    }
}

struct IslandRoot: View {
    @ObservedObject var hub: Hub
    @Environment(\.accessibilityReduceMotion) var systemLowMotion
    private var lowMotion: Bool { systemLowMotion || !hub.options.behavior.animations }
    private var pageFade: AnyTransition {
        guard !lowMotion else { return .identity }
        let way: CGFloat = (hub.forward ? 1 : -1) * (hub.swiped ? 84 : 26)
        return .asymmetric(insertion: AnyTransition(Focus(from: CGSize(width: way, height: 0), scale: hub.swiped ? 1 : 0.98)).animation(Motion.page.delay(hub.swiped ? 0.02 : 0.05)),
                           removal: AnyTransition(Focus(scale: 1)).animation(.easeOut(duration: 0.12)))
    }
    private var contentFade: AnyTransition {
        // No scale: a list that begins its life in a smaller panel stays scrolled a little to the side.
        lowMotion ? .identity : .asymmetric(insertion: AnyTransition(Focus(from: CGSize(width: 0, height: -8), scale: 1)).animation(Motion.page.delay(0.04)),
                                            removal: AnyTransition(Focus(scale: 0.97)).animation(.easeOut(duration: 0.12)))
    }

    var body: some View {
        VStack(spacing: 0) {
            shape
            if hub.open {
                NavPill(hub: hub, shelf: hub.shelf, downloads: hub.downloads, keys: hub.keys)
                    .scaleEffect(hub.options.appearance.scale, anchor: .bottom)
                    .frame(width: hub.menuSize.width, height: hub.menuSize.height, alignment: .bottom)
                    .background(.black.opacity(GlassPanel.trace))
                    .transition(menuFade)
                if let card = hub.card {
                    let scale = hub.options.appearance.scale
                    let size = card.size(hub.options.popups)
                    NotchCardView(card: card, still: lowMotion, options: hub.options.popups, liveHamster: hub.options.compact.liveHamster)
                        .scaleEffect(scale)
                        .frame(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
                        .padding(.top, 9)
                        .modifier(AgentAccessorySurface(appearance: hub.options.appearance, overWindow: hub.overWindow,
                                                        enabled: card.kind == .question))
                        .onTapGesture { if card.kind != .question, let page = hub.cardPage { hub.visit(page) } }
                        .padding(.top, 9).transition(contentFade)
                }
            }
        }
        .animation(lowMotion ? nil : Motion.page, value: hub.page)
        .animation(lowMotion ? nil : Motion.page, value: hub.music)
        .animation(lowMotion ? nil : Motion.page, value: hub.smartShelf)
        .animation(lowMotion ? nil : Motion.page, value: hub.monitorPro)
        .animation(lowMotion ? nil : Motion.page, value: hub.outputRows)
        .animation(lowMotion ? nil : Motion.page, value: hub.homeBlocks)
        .animation(lowMotion ? nil : Motion.page, value: hub.agentCount)
        .animation(lowMotion ? nil : Motion.page, value: hub.options.tabs)
        .animation(lowMotion ? nil : hub.open ? Motion.opening : Motion.closing, value: hub.open)
        .animation(lowMotion ? nil : hub.card == nil ? Motion.closing : Motion.opening, value: hub.card?.kind)
        .animation(lowMotion ? nil : Motion.opening, value: hub.collapsedWidth)
        .animation(lowMotion ? nil : Motion.status, value: hub.activity)
        // An edge change is a transfer. Do not fade out a copy on the old edge.
        .transaction(value: hub.options.popups.agentEdge) {
            $0.animation = nil
            $0.disablesAnimations = true
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white).tint(obLilac)
        .environment(\.locale, hub.language.locale)
        .transaction { transaction in
            if lowMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
        .environment(\.tileLook, !hub.options.appearance.isGlass ? .black : hub.overWindow ? .shaded : .clear)
        .preferredColorScheme(.dark)
    }

    /// The menu slides out from under the panel after it has opened, and is gone first.
    private var menuFade: AnyTransition {
        lowMotion ? .identity : .asymmetric(insertion: AnyTransition(Focus(from: CGSize(width: 0, height: -22), scale: 0.86)).animation(Motion.opening.delay(0.1)),
                                            removal: AnyTransition(Focus(to: CGSize(width: 0, height: -16), scale: 0.9)).animation(.easeOut(duration: 0.1)))
    }

    private var shape: some View {
        let size = hub.size, content = hub.contentSize, panel = SectionID.panel(around: content)
        let closed = !hub.open && (hub.card == nil || hub.isSlim(hub.card))
        return ZStack(alignment: .top) {
            PanelFill(appearance: hub.options.appearance, closed: !hub.open && !hub.extendedCard, overWindow: hub.overWindow, still: lowMotion)
            if hub.open {
                ZStack(alignment: .top) {
                    Group {
                        switch hub.page {
                        case .overview: Overview(hub: hub)
                        case .shelf: ShelfPage(shelf: hub.shelf, downloads: hub.downloads, keys: hub.keys, smart: hub.smartShelf, toggle: hub.toggleSmartShelf)
                        case .music: PlayerPage(player: hub.player, hub: hub)
                        case .monitor:
                            if hub.monitorPro { MonitorProPage(monitor: hub.monitor, back: hub.toggleMonitorPro) }
                            else { MonitorPage(monitor: hub.monitor, tray: hub.tray, hub: hub) }
                        case .agents: AgentsPage(agents: hub.agents, hub: hub)
                        case .clipboard: ClipboardPage(clipboard: hub.clipboard, keys: hub.keys)
                        case .shots: ShotsPage(shots: hub.shots, hub: hub)
                        case .apps: AppsPage(catalog: hub.apps, hub: hub)
                        case .prefs: PrefsPage(hub: hub)
                        }
                    }
                    .frame(width: content.width, height: content.height)
                    .legible(on: hub.options.appearance.isGlass)
                    .keyPage(hub.keys, page: hub.page, still: lowMotion)
                    .modifier(SwipeShift(swipe: hub.swipe, page: hub.page.rawValue))
                    .id(hub.page)
                    .transition(pageFade)
                    if hub.dropping {
                        Color.black
                        VStack(spacing: 7) {
                            Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 30, weight: .medium)).foregroundStyle(obLilac)
                            Text(tr("Відпусти, щоб додати на полицю", "Drop to add to Files")).font(.system(size: 17, weight: .medium))
                        }.frame(maxHeight: .infinity)
                    }
                }
                .frame(width: content.width, height: content.height, alignment: .top).padding(.top, SectionID.topHeight)
                .id(hub.language)
                .frame(width: panel.width, height: panel.height, alignment: .top)
                .scaleEffect(hub.options.appearance.scale, anchor: .top)
                .frame(width: size.width, height: size.height, alignment: .top)
                .transition(contentFade)
                if hub.activity.visible {
                    let side = min(100, (size.width - hub.cameraWidth) / 2 - 16)
                    AgentStrip(activity: hub.activity, camera: hub.cameraWidth, side: side, moves: !lowMotion,
                               liveHamster: hub.options.compact.liveHamster)
                        .frame(height: SectionID.topHeight * hub.options.appearance.scale)
                        .overlay {
                            HStack(spacing: hub.cameraWidth) {
                                AgentStripTarget(hub: hub, left: true).frame(width: side)
                                AgentStripTarget(hub: hub, left: false).frame(width: side)
                            }
                        }.transition(.opacity)
                }
            } else if case .volume(let level) = hub.card, hub.isSlim(hub.card) {
                VolumeStrip(level: level, camera: hub.cameraWidth)
                    .frame(width: hub.cardSize.width, height: hub.cardSize.height)
                    .transition(.opacity)
            } else if let card = hub.card {
                NotchCardView(card: card, still: lowMotion, options: hub.options.popups, liveHamster: hub.options.compact.liveHamster)
                    .id(card.kind)
                    .scaleEffect(hub.options.appearance.scale, anchor: .top)
                    .frame(width: hub.cardSize.width, height: hub.cardSize.height - hub.cameraHeight, alignment: .top)
                    .padding(.top, hub.cameraHeight)
                    .legible(on: hub.extendedCard && hub.options.appearance.isGlass)
                    .transition(contentFade)
                if hub.activity.visible {
                    AgentStrip(activity: hub.activity, camera: hub.cameraWidth, side: hub.activity.side, moves: !lowMotion,
                               liveHamster: hub.options.compact.liveHamster)
                        .frame(height: hub.cameraHeight).transition(.opacity)
                }
            } else {
                CompactStrip(hub: hub, player: hub.player, shelf: hub.shelf, airpods: hub.airpods, downloads: hub.downloads)
                    .frame(width: hub.smallSize.width, height: hub.smallSize.height)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipShape(Island(radius: closed ? 14 : hub.options.appearance.corner * hub.options.appearance.scale))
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
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        let width = max(0,(hub.collapsedWidth - hub.cameraWidth - 20) / 2)
        let playing = hub.options.compact.music && player.showsPlayback
        let downloading = hub.showsDownloads
        let live = hub.options.compact.liveHamster
        let moves = hub.options.behavior.animations && !reduced
        let side = min(24, hub.cameraHeight - 3)
        let charge = airpods.pair?.charge
        let codexInline = hub.activity.both || downloading || playing || charge?.lowest != nil || shelf.count > 0
        let claudeInline = hub.activity.both || downloading || playing || airpods.pair != nil
        HStack(spacing: 0) {
            if hub.activity.fillsStrip {
                AgentStrip(activity: hub.activity, camera: hub.cameraWidth, side: hub.activity.side, moves: moves,
                           liveHamster: live)
                    .frame(width: hub.cameraWidth + 2 * hub.activity.compactSide(downloading: downloading))
                    .overlay(alignment: .trailing) {
                        if downloading {
                            DownloadRing(share: downloads.share, side: 18).frame(width: AgentActivity.downloadSlot)
                        }
                    }
            } else if width >= 24 {
                Group {
                    if hub.activity.codex.visible {
                        AgentBadge(agent: .codex, status: hub.activity.codex, showsQuota: codexInline, moves: hub.options.behavior.animations && !reduced)
                    } else if downloading && hub.activity.claude.visible {
                        DownloadRing(share: downloads.share, side: 20)
                    } else if playing, let art = player.picture {
                        Image(nsImage: art).filling().frame(width: 22,height: 22).clipShape(.rect(cornerRadius: 6))
                            .id(ObjectIdentifier(art)).transition(.blurReplace)
                    } else if playing && live {
                        LiveHamster(side: side, mood: player.isPlaying ? .music : .idle, moves: moves)
                    } else if playing {
                        Image(systemName: "music.note").foregroundStyle(obLilac)
                    } else if downloading {
                        DownloadRing(share: downloads.share, side: 20)
                    } else if airpods.pair != nil && live {
                        LiveHamster(side: side, mood: charge?.isLow == true ? .asleep : .music, moves: moves)
                    } else if airpods.pair != nil {
                        Hamster(side: min(24, hub.cameraHeight - 3), headphones: true, asleep: charge?.isLow == true, headOnly: true)
                    } else if hub.activity.claude.visible {
                        AgentQuota(agent: .claude, status: hub.activity.claude)
                    } else if live {
                        LiveHamster(side: side, moves: moves)
                    } else {
                        NotchlyMark(side: min(22, hub.cameraHeight - 3))
                    }
                }.frame(width: width)
                Color.clear.frame(width: hub.cameraWidth)
                Group {
                    if hub.activity.claude.visible {
                        AgentBadge(agent: .claude, status: hub.activity.claude, showsQuota: claudeInline, moves: hub.options.behavior.animations && !reduced)
                    } else if downloading && playing {
                        // The music keeps its cover, the download takes the place of the wave.
                        DownloadRing(share: downloads.share, side: 19)
                    } else if downloading {
                        Text(downloads.share.map(SystemLoad.percent) ?? FileIcon.size(downloads.items.reduce(0) { $0 + $1.done }))
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(obBlue).lineLimit(1).minimumScaleFactor(0.7).padding(.trailing, 4)
                    } else if playing {
                        if player.isPlaying {
                            SoundWave(moves: hub.options.compact.wave && hub.options.behavior.animations && !reduced,
                                      style: hub.options.media.wave).accessibilityHidden(true)
                        } else {
                            Image(systemName: "pause.fill").font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white).accessibilityLabel(tr("Пауза", "Paused"))
                        }
                    } else if let charge, let level = charge.lowest {
                        Text(verbatim: "\(level)%").font(.system(size: 11.5, weight: .semibold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(charge.isLow ? obCoral : obLilac)
                            .accessibilityLabel("\(airpods.pair?.model.rawValue ?? ""): \(level)%")
                    } else if shelf.count > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "tray.fill").foregroundStyle(obBlue)
                            Text(shelf.count > 99 ? "99+" : String(shelf.count))
                        }.font(.system(size: 11,weight:.semibold))
                    } else if hub.activity.codex.visible {
                        AgentQuota(agent: .codex, status: hub.activity.codex)
                    } else {
                        Image(systemName: "chevron.down").font(.system(size: 11,weight:.bold)).foregroundStyle(.white.opacity(0.7))
                    }
                }.frame(width: width)
            }
        }.font(.system(size: 15, weight: .medium))
    }
}

/// The menu below the panel: a small piece of glass with all pages. Only the open one says its name.
struct NavPill: View {
    static let height: CGFloat = 37, gap: CGFloat = 9
    @ObservedObject var hub: Hub
    @ObservedObject var shelf: Shelf
    @ObservedObject var downloads: Downloads
    @ObservedObject var keys: KeyPilot
    var preview = false
    @Namespace private var space

    /// Whoever has no AI agents doesn't need their page, unless it is the only one.
    static func pages(_ hub: Hub) -> [SectionID] {
        let visible = hub.options.tabs.visible
        guard hub.agentCount == 0, hub.page != .agents, !hub.options.agents.watchesActivity else { return visible }
        let pages = visible.filter { $0 != .agents }
        return pages.isEmpty ? visible : pages
    }
    private var style: PanelOptions.Tabs.Style { hub.options.tabs.style }
    private var glass: Bool { style == .glass && hub.options.appearance.isGlass }

    var body: some View {
        let page = preview ? hub.options.tabs.start(.overview) : hub.page
        let tabs = hub.options.tabs
        HStack(spacing: 2) {
            ForEach(Self.pages(hub), id: \.self) { item in
                if item == .prefs && tabs.showPin {
                    pinButton
                }
                button(item.glyph, item.title, on: item == page, named: tabs.labels && item == page, marked: item == .shelf && shelf.count > 0) { hub.go(item) }
            }
            if tabs.hidden.contains(.prefs) && tabs.showPin { pinButton }
        }
        .modifier(NotchPill(style: style, glass: glass, overWindow: hub.overWindow))
        .contextMenu {
            Menu(tr("Видимі вкладки", "Visible tabs")) {
                ForEach(tabs.order, id: \.self) { item in
                    Toggle(item.title, isOn: Binding(
                        get: { !hub.options.tabs.hidden.contains(item) },
                        set: { hub.options.tabs.show(item, $0) }
                    )).disabled(!tabs.hidden.contains(item) && tabs.visible.count == 1)
                }
            }
            Button(tr("Налаштувати вкладки", "Customize tabs")) {
                hub.settingsPage = .tabs
                hub.openSettings()
            }
            Divider()
            Button(tr("Сховані значки", "Hidden icons")) { hub.showAppPopup() }
            Button(tr("Налаштувати рядок меню", "Customize menu bar")) {
                hub.settingsPage = .menuBar
                hub.openSettings()
            }
        }
    }

    private var pinButton: some View {
        button("pin.fill", hub.pinned ? tr("Відкріпити", "Unpin") : tr("Закріпити", "Pin"), on: hub.pinned) { hub.pinned.toggle() }
    }

    private func button(_ symbol: String, _ title: String, on: Bool, named: Bool = false, marked: Bool = false, action: @escaping () -> Void) -> some View {
        NotchTab(symbol: symbol, title: title, on: on, named: named, style: style, space: space,
                 marked: marked, focused: keys.active && keys.spot == nil && !preview,
                 showsDownload: symbol == SectionID.shelf.glyph && !preview && hub.showsDownloads,
                 share: symbol == SectionID.shelf.glyph ? downloads.share : nil,
                 action: action)
    }
}

/// The notch and its menu-bar accessory share the same material and selection geometry.
struct NotchPill: ViewModifier {
    let style: PanelOptions.Tabs.Style
    let glass: Bool
    let overWindow: Bool
    var light = false
    func body(content: Content) -> some View {
        content
        .padding(4)
        .background {
            if style == .line {
                RoundedRectangle(cornerRadius: 13).fill(Color(white: light ? 0.96 : 0.065))
                    .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder((light ? Color.black : Color.white).opacity(0.13), lineWidth: 0.7))
            } else {
                Capsule().fill((light ? Color.white : Color.black).opacity(!glass ? 0.94 : overWindow ? 0.66 : 0.5))
                    .overlay(Capsule().strokeBorder((light ? Color.black : Color.white).opacity(glass ? 0 : 0.16), lineWidth: 0.8))
            }
        }
        .modifier(PillGlass(on: glass))
        .fixedSize()
    }
}

struct NotchTab: View {
    let symbol: String
    let title: String
    let on: Bool
    let named: Bool
    let style: PanelOptions.Tabs.Style
    let space: Namespace.ID
    var light = false
    var marked = false
    var focused = false
    var showsDownload = false
    var share: Double?
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        let ink: Color = light ? .black : .white
        let accent: Color = light ? .indigo : obLilac
        Button(action: action) {
            HStack(spacing: 6) {
                if showsDownload {
                    DownloadRing(share: share, side: 15, line: 2.3, arrow: false)
                } else {
                    Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                        .overlay(alignment: .topTrailing) {
                            if marked { Circle().fill(obBlue).frame(width: 5, height: 5).offset(x: 2.5, y: -2) }
                        }
                }
                if named { Text(title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).fixedSize().transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .leading))) }
            }
            .foregroundStyle(on && style == .pearl ? (light ? Color.white : Color.black) :
                                on && style == .line ? accent : ink.opacity(on || hovered ? 1 : 0.8))
            .padding(.horizontal, named ? 13 : 0).frame(minWidth: 34).frame(height: 29)
            .background {
                // The mark of the open page glides from button to button.
                if on && symbol != "pin.fill" {
                    if style == .line {
                        Capsule().fill(accent).frame(width: 18, height: 2.5)
                            .matchedGeometryEffect(id: "line", in: space)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    } else {
                        Capsule().fill(ink.opacity(style == .pearl ? 1 : 0.2))
                            .matchedGeometryEffect(id: "page", in: space)
                    }
                    if focused { Capsule().strokeBorder(obLilac, lineWidth: 2) }
                } else if on || hovered {
                    Capsule().fill(ink.opacity(on && style == .pearl ? 1 : on ? 0.2 : 0.1))
                }
            }
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .onHover { hovered = $0 }.help(title).accessibilityLabel(title)
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct PillGlass: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.liquidGlass(in: Capsule(), clear: true) } else { content }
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
                HStack {
                    Text(tr("Кнопки", "Buttons"))
                    Spacer()
                    Text("←  ↑  ↓  →").foregroundStyle(obLilac)
                }
                Spacer(minLength: 0)
                Button { NSApp.terminate(nil) } label: {
                    Label(tr("Вийти з Notchly", "Quit Notchly"), systemImage: "power")
                        .frame(maxWidth: .infinity).frame(height: 28)
                        .tile(in: Capsule())
                }.buttonStyle(SoftAction()).keySpot("prefs.quit", round: 14) { NSApp.terminate(nil) }
            }.padding(.vertical, 8).frame(width: 143)
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    // Three names leave no room for a word beside them.
                    Image(systemName: "globe").frame(width: 18).foregroundStyle(obLilac).accessibilityLabel(tr("Мова", "Language"))
                    Spacer(minLength: 2)
                    HStack(spacing: 0) {
                        ForEach(AppLanguage.allCases, id: \.self) { lang in
                            let on = hub.language == lang
                            Button { hub.language = lang } label: {
                                Text(lang.name).font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(on ? .black : .white.opacity(0.74))
                                    .padding(.horizontal, 10).frame(height: 23)
                                    .background(on ? Color.white : .clear, in: Capsule())
                            }.buttonStyle(SoftAction()).accessibilityAddTraits(on ? .isSelected : []).keySpot("prefs." + lang.rawValue, round: 12) { hub.language = lang }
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
                }.buttonStyle(SoftAction()).keySpot("prefs.more", round: 14, act: hub.openSettings).padding(.top, 4)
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
        }.frame(maxHeight: .infinity).keySpot("prefs." + symbol, round: 8) { value.wrappedValue.toggle() }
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

extension NotchCard {
    var cardPage: SectionID? {
        switch kind {
        case .download: .shelf
        case .agent, .question: .agents
        case .shot: if case .shot(let news) = self, news.kind == .words || news.kind == .color { .clipboard } else { .shots }
        default: nil
        }
    }
}
