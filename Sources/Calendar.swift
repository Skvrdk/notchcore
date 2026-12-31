import EventKit
import SwiftUI

struct CalendarEvent: Identifiable, Equatable {
    var id: String, title: String
    var start: Date, end: Date
    var allDay = false
    var color = Color.blue
    var link: URL?

    /// The event worth a place in the closed island: it starts within `lead` minutes or started under 5 minutes ago.
    static func upcoming(in events: [CalendarEvent], at now: Date, lead: Double) -> CalendarEvent? {
        events.filter { !$0.allDay && $0.start.timeIntervalSince(now) <= lead * 60 && now < min($0.end, $0.start + 300) }
            .min { $0.start < $1.start }
    }

    func countdown(at now: Date) -> String {
        let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        return minutes > 0 ? String(localized: "\(minutes) мин") : String(localized: "сейчас")
    }

    static func meetingLink(in text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let links = detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url) ?? []
        return links.first { url in
            url.scheme == "https" && ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "telemost.yandex.ru"]
                .contains { url.host() == $0 || url.host()?.hasSuffix("." + $0) == true }
        }
    }
}

/// Loads the coming week and keeps it fresh. Asks for access only when the user turns the calendar on.
final class CalendarFeed {
    private let store = EKEventStore()
    private let island: Island
    private var timer: Timer?

    init(island: Island) {
        self.island = island
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in self?.refresh() }
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.tick() }
    }

    func requestAccess(_ done: @escaping (Bool) -> Void) {
        store.requestFullAccessToEvents { granted, _ in
            DispatchQueue.main.async { done(granted); self.refresh() }
        }
    }

    func refresh() {
        guard setting("calendar"), EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            island.events = []
            return tick()
        }
        let today = Calendar.current.startOfDay(for: .now)
        let week = store.predicateForEvents(withStart: today, end: Calendar.current.date(byAdding: .day, value: 7, to: today)!, calendars: nil)
        island.events = store.events(matching: week).map { event in
            CalendarEvent(id: "\(event.eventIdentifier ?? "")\(event.startDate.timeIntervalSince1970)", title: event.title ?? String(localized: "Без названия"),
                          start: event.startDate, end: event.endDate, allDay: event.isAllDay, color: Color(cgColor: event.calendar.cgColor),
                          link: CalendarEvent.meetingLink(in: [event.url?.absoluteString, event.location, event.notes].compactMap { $0 }.joined(separator: "\n")))
        }
        tick()
    }

    private func tick() {
        island.now = .now
        let next = CalendarEvent.upcoming(in: island.events, at: .now, lead: number("calendarLead"))
        if next != island.nextEvent { island.nextEvent = next }
    }
}
