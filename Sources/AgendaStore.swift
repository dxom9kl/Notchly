import AppKit
import EventKit

/// Only detached value snapshots leave this actor. Keep the EKEventStore,
/// its writable objects and synchronous event queries off the UI thread.
actor AgendaStore:AgendaProvider {
    private lazy var store = EKEventStore()
    private struct Pending {
        var token:Any
        var request:CheckedContinuation<[AgendaReminder],Error>
    }
    private var pending:[UUID:Pending] = [:]
    enum Failure:Error { case notWritable,unavailable }

    func authorize(reminders:Bool) async throws -> Bool {
        if reminders { return try await store.requestFullAccessToReminders() }
        return try await store.requestFullAccessToEvents()
    }
    private func books(_ type:EKEntityType) -> [AgendaBook] {
        let selected = type == .event ? store.defaultCalendarForNewEvents:store.defaultCalendarForNewReminders()
        return store.calendars(for:type).map { calendar in
            .init(id:calendar.calendarIdentifier,title:calendar.title,writable:calendar.allowsContentModifications,
                  standard:calendar.calendarIdentifier == selected?.calendarIdentifier)
        }.sorted { a,b in a.title == b.title ? a.id < b.id:a.title.localizedStandardCompare(b.title) == .orderedAscending }
    }
    private static func tint(_ color:CGColor?) -> UInt32 {
        guard let rgb = color?.converted(to:CGColorSpace(name:CGColorSpace.sRGB)!,intent:.defaultIntent,options:nil),
              let channels = rgb.components,channels.count >= 3 else { return 0x74bafb }
        return channels.prefix(3).reduce(UInt32(0)) { value,item in value << 8 | UInt32((min(1,max(0,item))*255).rounded()) }
    }
    func snapshot(from:Date,until:Date,events:Bool,reminders:Bool) async throws -> AgendaSnapshot {
        try Task.checkCancellation()
        let read = events && EKEventStore.authorizationStatus(for:.event) == .fullAccess
        let tasks = reminders && EKEventStore.authorizationStatus(for:.reminder) == .fullAccess
        var summary = AgendaSnapshot(access:read,tasks:tasks)
        if read,until > from {
            summary.calendars = books(.event)
            let predicate = store.predicateForEvents(withStart:from,end:until,calendars:nil)
            let rows = store.events(matching:predicate).compactMap { event -> AgendaEvent? in
                guard let calendar = event.calendar,let start = event.startDate,let end = event.endDate,
                      event.status != .canceled,end > from,start < until,
                      event.attendees?.contains(where:{ $0.isCurrentUser && $0.participantStatus == .declined }) != true else { return nil }
                let id = calendar.calendarIdentifier+"."+event.calendarItemIdentifier+"."+String(start.timeIntervalSince1970)
                return AgendaEvent(id:id,title:event.title ?? "",start:start,end:end,allDay:event.isAllDay,place:event.location,
                    link:AgendaRules.meetingURL(event.url,event.location,event.notes),calendar:calendar.calendarIdentifier,tint:Self.tint(calendar.cgColor))
            }
            var seen = Set<String>()
            summary.events = Array(AgendaRules.ordered(rows).filter { seen.insert($0.id).inserted }.prefix(2400))
        }
        try Task.checkCancellation()
        if tasks {
            summary.lists = books(.reminder)
            summary.reminders = try await remindersList()
        }
        return summary
    }
    private func remindersList() async throws -> [AgendaReminder] {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled { continuation.resume(throwing:CancellationError());return }
                let predicate = store.predicateForIncompleteReminders(withDueDateStarting:nil,ending:nil,calendars:nil)
                let token = store.fetchReminders(matching:predicate) { [weak self] values in
                    let items = values?.compactMap { reminder -> AgendaReminder? in
                        guard let list = reminder.calendar else { return nil }
                        return .init(id:reminder.calendarItemIdentifier,title:reminder.title ?? "",due:reminder.dueDateComponents?.date,
                                     calendar:list.calendarIdentifier)
                    }.sorted { a,b in
                        if a.due == b.due { return a.id < b.id }
                        return (a.due ?? .distantFuture) < (b.due ?? .distantFuture)
                    }
                    Task { await self?.receive(id,items) }
                }
                pending[id] = .init(token:token,request:continuation)
            }
        } onCancel:{ Task { await self.cancel(id) } }
    }
    private func receive(_ id:UUID,_ items:[AgendaReminder]?) {
        guard let query = pending.removeValue(forKey:id) else { return }
        if let items { query.request.resume(returning:items) }
        else { query.request.resume(throwing:Failure.unavailable) }
    }
    private func cancel(_ id:UUID) {
        guard let query = pending.removeValue(forKey:id) else { return }
        store.cancelFetchRequest(query.token)
        query.request.resume(throwing:CancellationError())
    }
    func save(_ action:AgendaAction) throws {
        let type:EKEntityType = action.reminder ? .reminder:.event
        guard EKEventStore.authorizationStatus(for:type) == .fullAccess,action.valid(in:books(type)),
              let book = store.calendar(withIdentifier:action.target),book.allowsContentModifications else {
            throw Failure.notWritable
        }
        do {
            switch action {
            case .create(_,let title,let start,let end):
                let item = EKEvent(eventStore:store)
                item.calendar = book
                item.title = title.trimmingCharacters(in:.whitespacesAndNewlines)
                item.startDate = start
                item.endDate = end
                try store.save(item,span:.thisEvent,commit:true)
            case .remind(_,let title):
                let item = EKReminder(eventStore:store)
                item.calendar = book
                item.title = title.trimmingCharacters(in:.whitespacesAndNewlines)
                try store.save(item,commit:true)
            case .finish(_,let id):
                guard let item = store.calendarItem(withIdentifier:id) as? EKReminder,
                      item.calendar?.calendarIdentifier == book.calendarIdentifier,!item.isCompleted else { throw Failure.unavailable }
                item.isCompleted = true
                try store.save(item,commit:true)
            }
        } catch { store.reset();throw error }
    }
}
