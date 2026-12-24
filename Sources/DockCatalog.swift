import Foundation

/// Published identifiers remain stable when the gallery order changes.
enum DockGroup: String, CaseIterable, Identifiable {
    case time, timers, calendar, daily, people, media, controls, capture, tools, weather, system, actions, paste, developer
    var id: String { rawValue }
    var title: String {
        switch self {
        case .time: tr("Час", "Time")
        case .timers: tr("Таймери", "Timers")
        case .calendar: tr("Календар", "Calendar")
        case .daily: tr("Щодня", "Daily")
        case .people: tr("Люди", "People")
        case .media: tr("Музика та звук", "Music and sound")
        case .controls: tr("Керування", "Controls")
        case .capture: tr("Захоплення", "Capture")
        case .tools: tr("Інструменти", "Tools")
        case .weather: tr("Погода", "Weather")
        case .system: tr("Система", "System")
        case .actions: tr("Файли та дії", "Files and actions")
        case .paste: tr("Буфер обміну", "Clipboard")
        case .developer: tr("Розробка", "Developer")
        }
    }
}

enum DockWidget: String, CaseIterable, Codable, Identifiable, Sendable {
    case dial = "W01"
    case dayTime = "W02"
    case time = "W03"
    case world = "W04"
    case dayRing = "W05"
    case bigTime = "W06"
    case seconds = "W07"
    case stacked = "W08"
    case watch = "W09"
    case flip = "W10"
    case dayNumber = "W11"
    case dateLine = "W12"
    case monthDots = "W13"
    case yearDots = "W14"
    case focus = "W15"
    case timer = "W16"
    case stopwatch = "W17"
    case nextEvent = "W18"
    case agenda = "W19"
    case twoEvents = "W20"
    case calendar = "W21"
    case week = "W22"
    case meeting = "W23"
    case water = "W24"
    case tasks = "W25"
    case note = "W26"
    case glass = "W27"
    case waterTimer = "W28"
    case waterMini = "W29"
    case contact = "W30"
    case favorites = "W31"
    case mail = "W32"
    case track = "W33"
    case art = "W34"
    case titleOnly = "W35"
    case volume = "W36"
    case player = "W37"
    case miniPlayer = "W38"
    case muteMic = "W39"
    case output = "W40"
    case switches = "W41"
    case voice = "W42"
    case capture = "W43"
    case history = "W44"
    case picker = "W45"
    case emoji = "W46"
    case units = "W47"
    case web = "W48"
    case find = "W49"
    case windows = "W50"
    case weather = "W51"
    case city = "W52"
    case forecast = "W53"
    case wind = "W54"
    case degrees = "W55"
    case hours = "W56"
    case days = "W57"
    case sun = "W58"
    case dateWeather = "W59"
    case cpu = "W60"
    case rings = "W61"
    case memory = "W62"
    case network = "W63"
    case battery = "W64"
    case terminal = "W65"
    case disk = "W66"
    case shelf = "W67"
    case recent = "W68"
    case airdrop = "W69"
    case links = "W70"
    case shortcut = "W71"
    case agents = "W72"
    case sessions = "W73"
    case limit = "W74"
    case limits = "W75"
    case usage = "W76"
    case clipboard = "W77"
    case snippets = "W78"
    case lastCopy = "W79"
    case github = "W80"

    var id: String { rawValue }
    var group: DockGroup { details.0 }
    var symbol: String { details.3 }
    var span: CGFloat { details.4 }
    var label: String { let record = details; return tr(record.1, record.2,self == .time ? "Только время":nil) }
    func matches(_ query: String) -> Bool {
        let row = details, text = [id, row.1, row.2, label, group.title, row.0.rawValue].joined(separator: " ")
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { text.localizedCaseInsensitiveContains(String($0)) }
    }

    private var details: (DockGroup, String, String, String, CGFloat) {
        switch self {
        case .dial: (.time, "Циферблат", "Dial", "clock", 1)
        case .dayTime: (.time, "Час і день", "Day and time", "clock.badge", 2)
        case .time: (.time, "Час", "Time", "clock.fill", 1.7)
        case .world: (.time, "Світовий час", "World clock", "globe", 1.7)
        case .dayRing: (.time, "Прогрес дня", "Day progress", "circle.dashed.inset.filled", 1)
        case .bigTime: (.time, "Великий годинник", "Big clock", "deskclock.fill", 2.2)
        case .seconds: (.time, "Із секундами", "With seconds", "timer", 2.4)
        case .stacked: (.time, "Час у два рядки", "Stacked time", "hourglass", 1)
        case .watch: (.time, "Класичний годинник", "Classic clock", "clock.circle", 1)
        case .flip: (.time, "Перекидний годинник", "Flip clock", "rectangle.split.2x1.fill", 2.2)
        case .dayNumber: (.time, "День місяця", "Day of month", "calendar", 1)
        case .dateLine: (.time, "Повна дата", "Full date", "calendar.day.timeline.left", 2.2)
        case .monthDots: (.time, "Дні місяця", "Month dots", "square.grid.3x3.fill", 2.6)
        case .yearDots: (.time, "Дні року", "Year dots", "circle.grid.3x3.fill", 3)
        case .focus: (.timers, "Фокус і перерви", "Focus and breaks", "hourglass.bottomhalf.filled", 2.6)
        case .timer: (.timers, "Зворотний відлік", "Countdown", "timer", 1)
        case .stopwatch: (.timers, "Секундомір", "Stopwatch", "stopwatch", 1)
        case .nextEvent: (.calendar, "Далі", "Up next", "calendar.badge.clock", 2.6)
        case .agenda: (.calendar, "Сьогодні й далі", "Today and next", "calendar", 3)
        case .twoEvents: (.calendar, "Дві події", "Next two", "list.bullet.rectangle", 3.5)
        case .calendar: (.calendar, "Календар", "Calendar", "calendar", 1)
        case .week: (.calendar, "Тиждень", "Week", "calendar.day.timeline.leading", 3.6)
        case .meeting: (.calendar, "Зустріч", "Next meeting", "video.fill", 3.6)
        case .water: (.daily, "Вода", "Hydration", "drop.fill", 2.6)
        case .tasks: (.daily, "Нагадування", "Reminders", "checklist", 3.6)
        case .note: (.daily, "Швидка нотатка", "Quick note", "note.text", 3)
        case .glass: (.daily, "Склянка", "Glass of water", "waterbottle.fill", 2.6)
        case .waterTimer: (.daily, "Коли пити", "Drink timer", "drop.degreesign.fill", 2.6)
        case .waterMini: (.daily, "Крапля", "Mini water", "drop.circle", 1)
        case .contact: (.people, "Контакт", "Contact", "person.crop.circle", 3.2)
        case .favorites: (.people, "Обрані", "Favorite people", "person.2.fill", 2.6)
        case .mail: (.people, "Непрочитані листи", "Unread mail", "envelope.fill", 2.6)
        case .track: (.media, "Зараз грає", "Now playing", "music.note", 3.2)
        case .art: (.media, "Обкладинка", "Cover art", "opticaldisc", 1)
        case .titleOnly: (.media, "Назва треку", "Track title", "text.alignleft", 4)
        case .volume: (.media, "Гучність", "Volume", "speaker.wave.2.fill", 1)
        case .player: (.media, "Плеєр", "Player controls", "playpause.fill", 4)
        case .miniPlayer: (.media, "Мініплеєр", "Mini player", "play.fill", 3)
        case .muteMic: (.media, "Мікрофон", "Mute microphone", "mic.fill", 1)
        case .output: (.media, "Вихід звуку", "Audio output", "headphones", 3.4)
        case .switches: (.controls, "Швидкі дії", "Quick controls", "switch.2", 1.1)
        case .voice: (.capture, "Диктофон", "Voice memo", "waveform", 1.1)
        case .capture: (.capture, "Знімок екрана", "Screenshot", "camera.viewfinder", 1)
        case .history: (.capture, "Останні знімки", "Capture history", "photo.stack", 1.24)
        case .picker: (.capture, "Піпетка", "Color picker", "eyedropper", 1)
        case .emoji: (.tools, "Емодзі", "Emoji", "face.smiling", 1)
        case .units: (.tools, "Одиниці виміру", "Unit converter", "arrow.left.arrow.right", 1)
        case .web: (.tools, "Пошук у мережі", "Web search", "globe", 1)
        case .find: (.tools, "Пошук файлів", "File search", "doc.text.magnifyingglass", 1)
        case .windows: (.tools, "Вікна", "Window switcher", "macwindow.on.rectangle", 1)
        case .weather: (.weather, "Погода зараз", "Weather", "cloud.sun.fill", 1.7)
        case .city: (.weather, "Погода в місті", "City weather", "building.2.fill", 2.2)
        case .forecast: (.weather, "Прогноз", "Forecast", "cloud.drizzle.fill", 2.32)
        case .wind: (.weather, "Вітер", "Wind", "wind", 1.75)
        case .degrees: (.weather, "Температура", "Temperature", "thermometer.medium", 1)
        case .hours: (.weather, "Наступні години", "Next hours", "clock.badge", 2.65)
        case .days: (.weather, "Сьогодні й далі", "Coming days", "cloud.sun.rain.fill", 2.7)
        case .sun: (.weather, "Схід і захід сонця", "Sunrise and sunset", "sunrise.fill", 2.05)
        case .dateWeather: (.weather, "Дата і погода", "Date and weather", "sun.max.fill", 2.15)
        case .cpu: (.system, "Процесор", "CPU history", "cpu", 1.8)
        case .rings: (.system, "Стан Mac", "System rings", "circle.circle", 1)
        case .memory: (.system, "Пам’ять", "Memory", "memorychip", 1.56)
        case .network: (.system, "Мережа", "Network activity", "arrow.up.arrow.down", 2)
        case .battery: (.system, "Акумулятор", "Battery", "battery.75percent", 1.68)
        case .terminal: (.system, "Термінал", "Terminal", "terminal.fill", 1)
        case .disk: (.system, "Сховище", "Storage", "externaldrive.fill", 1.5)
        case .shelf: (.actions, "Полиця", "File shelf", "tray.full.fill", 1.25)
        case .recent: (.actions, "Недавні файли", "Recent files", "clock.arrow.circlepath", 1)
        case .airdrop: (.actions, "AirDrop", "AirDrop", "airplayaudio", 1)
        case .links: (.actions, "Посилання", "Links", "link", 1.23)
        case .shortcut: (.actions, "Швидка команда", "Shortcut", "square.stack.3d.up.fill", 1.1)
        case .agents: (.actions, "Агенти", "Agents", "square.grid.3x3.fill", 1.18)
        case .sessions: (.actions, "Сеанси", "Agent sessions", "square.stack.fill", 1.85)
        case .limit: (.actions, "Залишок", "Remaining quota", "gauge.with.dots.needle.67percent", 1.48)
        case .limits: (.actions, "Ліміти", "Agent limits", "chart.bar.fill", 2.15)
        case .usage: (.actions, "Сьогодні", "Usage today", "chart.line.uptrend.xyaxis", 1.85)
        case .clipboard: (.paste, "Буфер обміну", "Clipboard", "doc.on.clipboard", 1.15)
        case .snippets: (.paste, "Шаблони", "Snippets", "text.quote", 1)
        case .lastCopy: (.paste, "Остання копія", "Last copy", "doc.on.doc", 2.3)
        case .github: (.developer, "Активність GitHub", "GitHub activity", "chevron.left.forwardslash.chevron.right", 3.55)
        }
    }
}
