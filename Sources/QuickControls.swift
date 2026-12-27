import AppKit
import Combine

/// These shortcuts affect Notchly only. No edits to Focus modes or system power preferences.
@MainActor
final class QuickControls: ObservableObject {
    enum Pin: String, CaseIterable, Identifiable {
        case awake, presentation, sound, focus, desktop, monitor
        var id: String { rawValue }
        var label: String {
            switch self {
            case .awake: "Awake"
            case .presentation: tr("Показ","Present","Показ")
            case .sound: tr("Звук","Output","Звук")
            case .focus: tr("Фокус","Focus","Фокус")
            case .desktop: tr("Віджети","Widgets","Виджеты")
            case .monitor: tr("Датчики","Meters","Датчики")
            }
        }
        var glyph: String {
            switch self {
            case .awake: "cup.and.saucer.fill"
            case .presentation: "rectangle.on.rectangle"
            case .sound: "speaker.wave.2.fill"
            case .focus: "moon.fill"
            case .desktop: "square.grid.2x2.fill"
            case .monitor: "gauge.with.dots.needle.50percent"
            }
        }
    }
    private static let pinsKey = "notchly.quick.pins"
    @Published private(set) var pins: [Pin] = {
        let saved = UserDefaults.standard.stringArray(forKey:pinsKey) ?? []
        var seen = Set<Pin>()
        let unique = saved.compactMap(Pin.init(rawValue:)).filter { seen.insert($0).inserted }
        return unique.isEmpty ? [.awake,.presentation,.sound,.focus] : Array(unique.prefix(4))
    }()
    @Published private(set) var presenting = false
    @Published private(set) var focusEnd: Date?
    var quiet: Bool { presenting || focusEnd != nil }
    private var focusTimer: Timer?
    private var feeds = Set<AnyCancellable>()
    private let signals = AwakeSignals()
    private var activity = Set<AwakeReason>()
    private var lastDemand: Set<AwakeReason>?
    private var menuDemand = Set<AwakeReason>()
    private var inspectors = Set<UUID>()
    var modeChanged: (() -> Void)?
    var onMarkChange: ((Bool,Double?,String?) -> Void)?
    private var awake: AwakeController { .shared }
    private var running = false

    func start(_ hub: Hub) {
        guard !running else { return }
        running = true
        hub.tray.onRuleDemand = { [weak self] demand in
            guard let self, menuDemand != demand else { return }
            menuDemand = demand
            DispatchQueue.main.async { [weak self] in self?.updateDemand() }
        }
        signals.onChange = { [weak self, weak hub] reasons, ac, percent in
            guard let self, running else { return }
            activity = reasons
            awake.updateInputs(reasonsWithPresentation, onAC:ac,percent:percent)
            hub?.tray.updateRules(onBattery:!ac && percent != nil,external:reasons.contains(.externalDisplay),
                                  call:reasons.contains(.meeting))
        }
        signals.attach(downloads:hub.downloads)
        signals.start()
        awake.objectWillChange.receive(on:DispatchQueue.main).sink { [weak self] _ in
            self?.updateDemand()
            self?.updateMark()
        }.store(in:&feeds)
        hub.$language.dropFirst().receive(on:DispatchQueue.main)
            .sink { [weak self] _ in self?.updateMark() }.store(in:&feeds)
        NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didWakeNotification)
            .merge(with: NotificationCenter.default.publisher(for:.NSSystemClockDidChange))
            .receive(on:DispatchQueue.main).sink { [weak self] _ in
                guard let self, let end = focusEnd else { return }
                if end <= Date() { setFocus(minutes:0) }
            }.store(in:&feeds)
        updateDemand()
        updateMark()
    }

    func stop() {
        running = false
        focusTimer?.invalidate()
        feeds.removeAll()
        signals.stop()
        awake.shutdown()
    }

    private var reasonsWithPresentation: Set<AwakeReason> {
        presenting ? activity.union([.presentation]) : activity
    }

    func updateMark() {
        onMarkChange?(awake.active,awake.remainingFraction,awake.active ? awake.summary : nil)
    }

    // Discover unselected tasks only while someone is in the task picker.
    func inspect(_ id: UUID, _ active: Bool) {
        if active { inspectors.insert(id) } else { inspectors.remove(id) }
        updateDemand()
    }

    private func updateDemand() {
        guard running else { return }
        var demand = inspectors.isEmpty ? awake.signalDemand : Set(AwakeReason.allCases)
        demand.remove(.presentation)
        demand.formUnion(menuDemand)
        guard demand != lastDemand else { return }
        lastDemand = demand
        signals.configure(enabled:demand)
    }

    func pin(_ item: Pin) {
        if pins.contains(item) {
            guard pins.count > 1 else { return }
            pins.removeAll { $0 == item }
        } else if pins.count < 4 {
            pins.append(item)
        }
        UserDefaults.standard.set(pins.map(\.rawValue),forKey:Self.pinsKey)
    }

    func reset() {
        if presenting { togglePresentation() }
        if focusEnd != nil { setFocus(minutes:0) }
        awake.resetPreferences()
        pins = [.awake,.presentation,.sound,.focus]
        UserDefaults.standard.removeObject(forKey:Self.pinsKey)
        UserDefaults.standard.removeObject(forKey:"notchly.awake.look")
    }

    func toggleAwake() {
        if awake.active || awake.manualActive { awake.stopAll() }
        else { awake.repeatLast() }
    }

    func togglePresentation() {
        presenting.toggle()
        DesktopWidgets.shared.presentationHidden = presenting
        awake.updateActive(reasonsWithPresentation)
        modeChanged?()
    }

    func setFocus(minutes: Int) {
        focusTimer?.invalidate()
        focusTimer = nil
        focusEnd = minutes > 0 ? Date().addingTimeInterval(60 * Double(minutes)) : nil
        if let end = focusEnd {
            let timer = Timer(fire:end,interval:0,repeats:false) { [weak self] _ in
                MainActor.assumeIsolated { self?.setFocus(minutes:0) }
            }
            RunLoop.main.add(timer,forMode:.common)
            focusTimer = timer
        }
        modeChanged?()
    }

    func allows(_ card: NotchCard) -> Bool {
        // Plugging in is a hardware action, like changing volume. Keep
        // the power card's own size, placement and illustration settings.
        if card.isIndicator || card.kind == .power || !quiet { return true }
        if presenting { return false }
        // Focus keeps explicit requests available but mutes incidental announcements.
        return card.kind == .question
    }
}

extension AwakeReason {
    var label: String {
        switch self {
        case .agent: tr("Агенти на Mac","Local agents","Агенты на Mac")
        case .download: tr("Завантаження","Downloads","Загрузки")
        case .build: tr("Збирання проєктів","Project builds","Сборки проектов")
        case .conversion: tr("Конвертація відео","Video conversion","Конвертация видео")
        case .meeting: tr("Дзвінки","Calls","Звонки")
        case .externalDisplay: tr("Зовнішній дисплей","External display","Внешний монитор")
        case .power: tr("Живлення від мережі","Power connected","Питание от сети")
        case .presentation: tr("Презентація","Presentation","Презентация")
        }
    }
    var glyph: String {
        switch self {
        case .agent: "sparkles"
        case .download: "arrow.down.circle"
        case .build: "hammer"
        case .conversion: "film"
        case .meeting: "phone"
        case .externalDisplay: "display"
        case .power: "powerplug"
        case .presentation: "rectangle.on.rectangle"
        }
    }
}

extension AwakeController {
    var summary: String {
        if failed { return tr("Не вдалося ввімкнути","Couldn’t start Awake","Не удалось включить") }
        if lowBattery { return tr("Низький заряд","Low battery","Низкий заряд") }
        var parts = [String]()
        if let minutes = remainingMinutes {
            parts.append(tr("Залишилось \(minutes) хв","\(minutes) min left","Осталось \(minutes) мин"))
        } else if manualActive {
            parts.append(tr("Без обмеження","Until stopped","Без ограничения времени"))
        }
        parts += AwakeReason.allCases.filter(activeReasons.contains).map(\.label)
        return parts.isEmpty ? tr("Вимкнено","Off","Выключено") : parts.joined(separator:" · ")
    }
}
