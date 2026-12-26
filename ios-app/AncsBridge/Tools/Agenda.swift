import EventKit
import Foundation

/// One line of the watch's calendar. Pure.
struct AgendaItem: Equatable {
    enum Kind: UInt8 { case event = 0, allDay = 1, reminder = 2 }
    let kind: Kind
    let title: String
    let start: Date
}

enum Agenda {
    static let maxItems = 10
    static let maxTitleBytes = 40
    /// How far ahead the watch looks.
    static let days = 7

    /// AGENDA payload, little-endian: status, count, then kind u8, start u32, length u8 and title for each.
    static func payload(_ items: [AgendaItem], limit: Int) -> [UInt8] {
        var bytes: [UInt8] = [InfoStatus.ready.rawValue, 0]
        for item in items.sorted(by: { $0.start < $1.start }).prefix(maxItems) {
            let title = item.title.utf8Prefix(maxTitleBytes)
            guard bytes.count + 6 + title.count <= limit else { break }
            bytes.append(item.kind.rawValue)
            bytes.appendLittle(UInt32(clamping: Int64(item.start.timeIntervalSince1970)))
            bytes.append(UInt8(title.count))
            bytes += title
            bytes[1] += 1
        }
        return bytes
    }
}

protocol AgendaSource {
    var allowed: Bool { get }
    func requestAccess() async -> Bool
    /// Events not finished yet and reminders with a date, called back on the main queue.
    func next(_ done: @escaping ([AgendaItem]) -> Void)
}

/// The iPhone's calendars and reminders. Read only, and only when the watch asks.
final class PhoneAgenda: AgendaSource {
    private let store = EKEventStore()

    var allowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    func requestAccess() async -> Bool {
        let events = (try? await store.requestFullAccessToEvents()) ?? false
        // Reminders are an extra: the calendar works without them
        _ = try? await store.requestFullAccessToReminders()
        return events
    }

    func next(_ done: @escaping ([AgendaItem]) -> Void) {
        let now = Date()
        let end = Calendar.current.date(byAdding: .day, value: Agenda.days, to: now) ?? now
        let events = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
            .filter { $0.status != .canceled }
            .map { AgendaItem(kind: $0.isAllDay ? .allDay : .event, title: $0.title ?? "Event", start: $0.startDate) }
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { done(events); return }
        let today = Calendar.current.startOfDay(for: now)
        store.fetchReminders(matching: store.predicateForIncompleteReminders(withDueDateStarting: today, ending: end, calendars: nil)) { found in
            let reminders = (found ?? []).compactMap { reminder -> AgendaItem? in
                guard let due = reminder.dueDateComponents.flatMap(Calendar.current.date(from:)) else { return nil }
                return AgendaItem(kind: .reminder, title: reminder.title ?? "Reminder", start: due)
            }
            DispatchQueue.main.async { done(events + reminders) }
        }
    }
}
