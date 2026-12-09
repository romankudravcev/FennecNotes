import EventKit
import Foundation

/// Opt-in: reads the event running right now to name the meeting and list its participants.
/// Only reads, never writes; nothing leaves the Mac.
@MainActor
final class CalendarService: ObservableObject {
    struct Match {
        var title: String
        var participants: [String]
    }

    @Published var enabled = UserDefaults.standard.bool(forKey: "calendarEnabled") {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "calendarEnabled")
            if enabled { Task { await requestAccess() } }
        }
    }
    @Published private(set) var status: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .event)

    private let store = EKEventStore()

    var hasAccess: Bool { status == .fullAccess }

    var statusText: String {
        switch status {
        case .fullAccess: return String(localized: "Zugriff erlaubt")
        case .denied, .restricted: return String(localized: "Zugriff verweigert. In Systemeinstellungen › Datenschutz › Kalender erlauben.")
        case .writeOnly: return String(localized: "Nur Schreibzugriff, FennecNotes braucht Lesezugriff.")
        case .notDetermined: return String(localized: "Noch nicht gefragt")
        @unknown default: return String(localized: "Unbekannt")
        }
    }

    func requestAccess() async {
        do {
            _ = try await store.requestFullAccessToEvents()
        } catch {
            // The status below tells the user what happened.
        }
        status = EKEventStore.authorizationStatus(for: .event)
    }

    /// Reads the permission again, e.g. after a trip to System Settings.
    func refreshStatus() {
        status = EKEventStore.authorizationStatus(for: .event)
    }

    struct Upcoming: Equatable {
        var title: String
        var start: Date
        var end: Date
        var isRunning: Bool { start <= Date() && end > Date() }
    }

    /// The meeting running now, or else the next one today. Nil without access or when the day is done.
    func nextEvent(now: Date = Date()) -> Upcoming? {
        guard enabled, hasAccess else { return nil }
        let endOfDay = Calendar.current.startOfDay(for: now).addingTimeInterval(24 * 3600)
        let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-4 * 3600), end: endOfDay, calendars: nil)
        let event = store.events(matching: predicate)
            .filter { !$0.isAllDay && $0.endDate > now && $0.status != .canceled }
            .sorted { $0.startDate < $1.startDate }
            .first
        guard let event else { return nil }
        return Upcoming(title: event.title ?? String(localized: "Termin"), start: event.startDate, end: event.endDate)
    }

    /// The event happening now (or starting within 10 minutes). Prefers events whose
    /// link or notes mention the meeting app, then the one that started most recently.
    func currentMeeting(appHint: MeetingApp?) -> Match? {
        guard enabled, hasAccess else { return nil }
        let now = Date()
        let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-4 * 3600), end: now.addingTimeInterval(600), calendars: nil)
        let candidates = store.events(matching: predicate).filter { event in
            !event.isAllDay && event.startDate <= now.addingTimeInterval(600) && event.endDate >= now
        }
        guard !candidates.isEmpty else { return nil }

        func mentionsApp(_ event: EKEvent) -> Bool {
            guard let hint = appHint else { return false }
            let haystack = [event.url?.absoluteString, event.notes, event.location].compactMap { $0 }.joined(separator: " ").lowercased()
            switch hint {
            case .teams: return haystack.contains("teams.microsoft") || haystack.contains("teams.live")
            case .slack: return haystack.contains("slack")
            }
        }

        let best = candidates.sorted { a, b in
            let ma = mentionsApp(a), mb = mentionsApp(b)
            if ma != mb { return ma }
            return a.startDate > b.startDate
        }.first!

        let participants = (best.attendees ?? []).compactMap { attendee -> String? in
            if attendee.isCurrentUser { return nil }
            if let name = attendee.name, !name.isEmpty, !name.contains("@") { return name }
            let address = attendee.url.absoluteString.replacingOccurrences(of: "mailto:", with: "")
            return address.isEmpty ? nil : address
        }
        return Match(title: best.title ?? "Meeting", participants: participants)
    }
}
