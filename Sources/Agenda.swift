import EventKit
import Foundation

struct NextEvent: Equatable {
    let title: String
    let start: Date
}

/// Le prochain rendez-vous du calendrier. L'accès n'est demandé que sur un clic.
@MainActor
final class Agenda {
    private var store = EKEventStore()

    var authorized: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    var refused: Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        return status != .fullAccess && status != .notDetermined
    }

    func request(_ done: @escaping @MainActor @Sendable () -> Void) {
        store.requestFullAccessToEvents { _, _ in
            Task { @MainActor in done() }
        }
    }

    /// Relit les calendriers après un changement d'autorisation.
    func reload() { store = EKEventStore() }

    /// Dans les 48 heures, hors journées entières.
    func next(now: Date = Date()) -> NextEvent? {
        guard authorized else { return nil }
        let end = now.addingTimeInterval(48 * 3600)
        let events = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
        let first = events.filter { !$0.isAllDay && $0.endDate > now }.min { $0.startDate < $1.startDate }
        return first.map { NextEvent(title: $0.title ?? "Sans titre", start: $0.startDate) }
    }
}
