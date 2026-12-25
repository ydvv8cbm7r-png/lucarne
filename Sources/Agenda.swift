import EventKit
import Foundation

/// Les prochains rendez-vous du calendrier. L'accès n'est demandé que sur un clic.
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

    /// Les premiers des 48 heures qui viennent, hors journées entières.
    func upcoming(now: Date = Date(), limit: Int = 4) -> [NextEvent] {
        guard authorized else { return [] }
        let end = now.addingTimeInterval(48 * 3600)
        let events = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
        return events.filter { !$0.isAllDay && $0.endDate > now }
            .sorted { $0.startDate < $1.startDate }
            .prefix(limit)
            .map { NextEvent(title: $0.title ?? "Sans titre", start: $0.startDate, end: $0.endDate,
                             link: MeetingLink.find([$0.url?.absoluteString, $0.location, $0.notes])) }
    }
}
