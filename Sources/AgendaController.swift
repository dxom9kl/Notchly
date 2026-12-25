import SwiftUI
import EventKit
import Combine

extension AgendaEvent {
    var color:Color { Color(dock:tint) }
    var status:String { allDay ? tr("Увесь день","All day"):start.formatted(date:.omitted,time:.shortened) }
    /// A tile has no heading with the day, so what doesn't begin today says when it does.
    func when(_ now:Date = .now) -> String {
        guard start > now,!Calendar.current.isDate(start,inSameDayAs:now) else { return status }
        let day = WidgetCalendars(start).format(.dateTime.weekday(.abbreviated).day())
        return allDay ? day:day+", "+status
    }
}

@MainActor
final class DockCalendar:ObservableObject {
    private let source:(any AgendaProvider)?
    @Published private(set) var state = AgendaSnapshot()
    @Published private(set) var monthEvents:[AgendaEvent] = []
    @Published private(set) var busy = false
    @Published private(set) var saving = false
    @Published private(set) var issue:String?
    @Published private(set) var zoneRevision = 0
    private var visible = Set<DockWidget>()
    private var panel:UUID?
    private var showingReminders = false
    private var range:DateInterval?
    private var revision = 0
    private var session = 0
    private var next:Task<Void,Never>?
    private var reading:Task<Void,Never>?
    private var changes:AnyCancellable?
    private var failed = false
    /// Just ticked. They keep their place for a moment, so a second click can't hit the reminder below.
    @Published private(set) var finished:[String:AgendaReminder] = [:]
    var access:Bool { state.access }
    var tasks:Bool { state.tasks }
    var calendars:[AgendaBook] { state.calendars }
    var lists:[AgendaBook] { state.lists }
    private var wantsDates:Bool {
        !visible.isDisjoint(with:[.nextEvent,.agenda,.twoEvents,.meeting]) || (panel != nil && !showingReminders)
    }
    private var wantsTasks:Bool { visible.contains(.tasks) || (panel != nil && showingReminders) }

    init(source:(any AgendaProvider)? = AgendaStore()) { self.source = source }

    func request(_ forReminders:Bool) {
        guard let source,!busy else { return }
        let current = session
        busy = true
        Task { [weak self] in
            do {
                let result = try await source.authorize(reminders:forReminders)
                guard let self,current == session else { return }
                busy = false
                issue = result ? nil:tr("Надай доступ у Системних параметрах.","Grant access in System Settings.")
                refresh()
            } catch {
                guard let self,current == session else { return }
                busy = false
                issue = error.localizedDescription
            }
        }
    }
    func use(_ ids:Set<DockWidget>) {
        let needed = ids.intersection([.nextEvent,.agenda,.twoEvents,.meeting,.tasks])
        guard visible != needed else { return }
        visible = needed
        sync()
    }
    @discardableResult
    func present(reminders:Bool,dates:[Date]) -> UUID {
        let id = UUID()
        panel = id
        showingReminders = reminders
        range = reminders ? nil:Self.interval(dates)
        monthEvents = []
        issue = nil
        sync()
        return id
    }
    func dismiss(_ id:UUID?) {
        guard let id,panel == id else { return }
        panel = nil
        range = nil
        monthEvents = []
        issue = nil
        sync()
    }
    func updateMonth(_ dates:[Date],for id:UUID?) {
        guard id != nil,panel == id,!showingReminders else { return }
        let target = Self.interval(dates)
        if range != target {
            range = target
            monthEvents = []
            refresh()
        }
    }
    private static func interval(_ dates:[Date]) -> DateInterval? {
        guard let first = dates.first,let last = dates.last,
              let end = Calendar.current.date(byAdding:.day,value:1,to:last),end > first else { return nil }
        return .init(start:first,end:end)
    }
    private func sync() {
        guard wantsDates || wantsTasks else {
            changes = nil
            revision &+= 1
            session &+= 1
            reading?.cancel();reading = nil
            next?.cancel();next = nil
            state = .init()
            busy = false
            issue = nil
            return
        }
        guard source != nil else { return }
        if changes == nil {
            let notifications:[Notification.Name] = [.EKEventStoreChanged,.NSSystemTimeZoneDidChange,
                .NSCalendarDayChanged,NSLocale.currentLocaleDidChangeNotification,.NSSystemClockDidChange]
            changes = Publishers.MergeMany(notifications.map { NotificationCenter.default.publisher(for:$0) })
                .debounce(for:.milliseconds(300),scheduler:DispatchQueue.main)
                .sink { [weak self] note in
                    if note.name != .EKEventStoreChanged { self?.zoneRevision &+= 1 }
                    self?.refresh()
                }
        }
        refresh()
    }
    func refresh() {
        next?.cancel();next = nil
        reading?.cancel();reading = nil
        revision &+= 1
        guard let source,wantsDates || wantsTasks else { return }
        let job = revision, dates = wantsDates, tasks = wantsTasks
        let calendar = Calendar.current
        let now = Date()
        let start = calendar.startOfDay(for:now)
        let end = calendar.date(byAdding:.day,value:14,to:now) ?? now+14*86400
        let month = range
        // Read once when the displayed grid and the upcoming list overlap.
        let overlap = month.map { $0.end >= start && $0.start <= end } ?? false
        let from = overlap ? min(month?.start ?? start,start):start
        let until = overlap ? max(month?.end ?? end,end):end
        busy = true
        reading = Task { [weak self] in
            do {
                var summary = try await source.snapshot(from:from,until:until,events:dates,reminders:tasks)
                try Task.checkCancellation()
                var page = [AgendaEvent]()
                if let month,summary.access {
                    if overlap { page = summary.events.filter { $0.start < month.end && $0.end > month.start } }
                    else {
                        let other = try await source.snapshot(from:month.start,until:month.end,events:true,reminders:false)
                        page = other.events
                    }
                }
                try Task.checkCancellation()
                summary.events = summary.events.filter { $0.start < end && $0.end > now }
                guard let self,job == revision else { return }
                if state != summary { state = summary }
                if monthEvents != page { monthEvents = page }
                busy = false
                if failed { failed = false;issue = nil }
                if summary.access || summary.tasks { schedule() }
            } catch {
                guard let self,!Task.isCancelled,job == revision else { return }
                // What was read before stays, and another try follows. An empty answer would look like a missing permission.
                busy = false;failed = true
                issue = tr("Не вдалося завантажити дані.","Could not load this calendar.","Не удалось загрузить календарь.")
                schedule()
            }
        }
    }
    private func schedule() {
        let soon = failed ? 20:state.events.map(\.end).min()?.timeIntervalSinceNow ?? 300
        next = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(max(1,min(300,soon+0.3))),tolerance:.milliseconds(250)) } catch { return }
            self?.refresh()
        }
    }
    func list(_ entry:DockEntry) -> [AgendaEvent] {
        AgendaRules.upcoming(state.events,after:Date(),calendar:entry.options["calendar"] ?? "",meetings:entry.widget == .meeting)
    }
    func reminders(_ id:String) -> [AgendaReminder] {
        guard !finished.isEmpty else { return state.reminders.filter { id.isEmpty || $0.calendar == id } }
        // The ones that were just ticked stay where they stood.
        var list = state.reminders
        for item in finished.values where !list.contains(where:{ $0.id == item.id }) { list.append(item) }
        return list.filter { id.isEmpty || $0.calendar == id }
            .sorted { a,b in a.due == b.due ? a.id < b.id:(a.due ?? .distantFuture) < (b.due ?? .distantFuture) }
    }
    func finish(_ item:AgendaReminder) {
        guard !saving,finished[item.id] == nil else { return }
        finished[item.id] = item
        commit(.finish(book:item.calendar,item:item.id)) {}
        Task { [weak self] in
            try? await Task.sleep(for:.seconds(1.5))
            self?.finished[item.id] = nil
        }
    }
    func commit(_ action:AgendaAction,done:@escaping ()->Void) {
        guard !saving,let source else { return }
        let books = action.reminder ? lists:calendars
        guard action.valid(in:books),action.reminder ? tasks:access else {
            issue = tr("Лише для читання","Read only","Только чтение")
            return
        }
        saving = true
        let original = panel
        Task { [weak self] in
            do {
                try await source.save(action)
                guard let self else { return }
                saving = false
                if original == panel { issue = nil;done() }
                refresh()
            } catch {
                guard let self else { return }
                saving = false
                if original == panel {
                    issue = tr("Не збережено. Перевір права або обери інший список.",
                               "Not saved. Check access or choose a different list.",
                               "Не сохранено. Проверь доступ или выбери другой список.")
                }
                refresh()
            }
        }
    }
    deinit { reading?.cancel();next?.cancel() }
}
