import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension AgentInboxService {
    /// Google gives the event's web page. Apple Calendar has none, so its event opens in Calendar through the
    /// undocumented `ical://ekevent/` scheme (approved by the user, 2026-11-28).
    static func pageURL(_ event: CalendarEvent) -> String? {
        guard event.platform == CalendarEventPlatform.macOSCalendar else { return event.url?.absoluteString }
        // platformId is "<eventIdentifier>::<occurrence seconds>".
        // Calendar expects the identifier unescaped, as in "ical://ekevent/<calendar UUID>:<event UUID>".
        guard let range = event.platformId.range(of: "::", options: .backwards) else { return nil }
        return URL(string: "ical://ekevent/\(event.platformId[..<range.lowerBound])?method=show&options=more")?.absoluteString
    }

    /// Signals are recorded when they come due, at that time, so the inbox holds no future reservations to keep in sync.
    /// Deselected providers cancel pending signals; selected providers retain theirs across temporary fetch failures.
    func reconcileCalendar(_ snapshot: AgentCalendarSnapshot, now: Date = .now, calendar: Calendar = .current) throws {
        let successful = snapshot.successfulProviders.intersection(snapshot.selectedProviders ?? snapshot.successfulProviders)
        try dbQueue.write { db in
            try Self.removeInvalidatedCalendarSignals(snapshot, now: now, in: db)
            let sources = try AgentSourceRecord.fetchAll(db, sql: "SELECT * FROM agent_event_sources WHERE kind='calendar'")
            for var source in sources {
                let options = source.sourceOptions
                let active = source.enabled && !successful.isEmpty
                let events = snapshot.events.filter {
                    successful.contains(AgentCalendarSnapshot.provider(for: $0)) && !$0.isDeclined && (options.acceptedOnly != true || $0.isAttending)
                }
                var instruction = AgentSourcePrompt.agendaInstruction(source)
                if let selected = snapshot.selectedProviders, !selected.isSubset(of: successful) {
                    instruction = L10n.agentCalendarPartialAgendaNote + "\n" + instruction
                }
                var signals: [AgentEventRecord] = []
                func signal(key: String, note: String, ref: String, url: String? = nil) -> AgentEventRecord {
                    AgentEventRecord(
                        id: UUID.v7().uuidString, agentID: source.agentID, sourceID: source.id, key: key, topic: nil,
                        note: note, ref: ref, occurredAt: now, taskID: nil, handledAt: nil, createdAt: now, url: url
                    )
                }
                if active, let daily = source.dailyAt.flatMap(Self.dailyComponents),
                   let at = calendar.date(bySettingHour: daily.hour, minute: daily.minute, second: 0, of: now), at <= now,
                   let end = calendar.dateInterval(of: .day, for: now)?.end {
                    let day = calendar.dateComponents([.year, .month, .day], from: now)
                    let date = String(format: "%04d-%02d-%02d", day.year!, day.month!, day.day!)
                    let agenda = events.filter { $0.startDate < end && $0.endDate > now }
                    signals.append(signal(
                        key: "daily:" + date,
                        note: Self.agendaNote(L10n.agentCalendarDailyAgenda, instruction, agenda, showsDate: false, calendar),
                        ref: "{\"date\":\"\(date)\"}"
                    ))
                }
                // Only on its weekday, so a week whose day passed while the app was closed gets no late signal.
                if active, let weekly = options.weeklyAt.flatMap(Self.dailyComponents), calendar.component(.weekday, from: now) == options.weekday,
                   let at = calendar.date(bySettingHour: weekly.hour, minute: weekly.minute, second: 0, of: now), at <= now {
                    var iso = Calendar(identifier: .iso8601)
                    iso.timeZone = calendar.timeZone
                    let week = iso.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)
                    let key = String(format: "%04d-W%02d", week.yearForWeekOfYear!, week.weekOfYear!)
                    let agenda = events.filter { $0.startDate < now.addingTimeInterval(7 * 86400) && $0.endDate > now }
                    signals.append(signal(
                        key: "weekly:" + key,
                        note: Self.agendaNote(L10n.agentCalendarWeeklyAgenda, instruction, agenda, showsDate: true, calendar),
                        ref: "{\"week\":\"\(key)\"}"
                    ))
                }
                var meetingKeys: Set<String> = []
                for event in events where event.startDate > now && !event.isAllDay {
                    let key = "meeting:\(event.displayID):\(event.startDate.ISO8601Format())"
                    meetingKeys.insert(key)
                    guard active, let lead = source.leadHours, event.startDate.addingTimeInterval(-lead * 3600) <= now else { continue }
                    let ref = JSONValue.object([
                        "provider": .string(AgentCalendarSnapshot.provider(for: event)), "calendar_id": .string(event.calendarID),
                        "event_id": .string(event.platformId), "start": .string(event.startDate.ISO8601Format()),
                    ])
                    try signals.append(signal(
                        key: key, note: L10n.agentCalendarMeetingNote(event.title),
                        ref: String(decoding: JSONEncoder().encode(ref), as: UTF8.self), url: Self.pageURL(event)
                    ))
                }
                // A meeting that moved, disappeared, or started drops its unhandled signal, even with notifications off.
                let pending = try AgentEventRecord.fetchAll(db, sql: """
                SELECT * FROM agent_event_inbox WHERE sourceID=? AND handledAt IS NULL AND key LIKE 'meeting:%'
                """, arguments: [source.id])
                for event in pending {
                    if let provider = Self.provider(of: event), successful.contains(provider), !meetingKeys.contains(event.key ?? "") {
                        try event.delete(db)
                    }
                }
                guard active else { continue }
                var recorded = 0
                for signal in signals {
                    // The unique key keeps each date, week, and meeting start to one signal, handled or not.
                    try signal.insert(db, onConflict: .ignore)
                    recorded += db.changesCount
                }
                source.lastReadCount = snapshot.events.count
                source.lastRecordedCount = recorded
                source.lastIntakeAt = now
                try source.update(db)
            }
        }
    }

    private static func provider(of event: AgentEventRecord) -> String? {
        event.ref.flatMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }?.objectValue?["provider"]?.stringValue
    }

    /// Lists the event names, dropping the latest ones that do not fit the note limit; the agent reads details from the calendar.
    static func agendaNote(
        _ header: (Int) -> String, _ instruction: String, _ events: [CalendarEvent], showsDate: Bool, _ calendar: Calendar
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = showsDate ? "M/d HH:mm" : "HH:mm"
        let dateOnly = DateFormatter()
        dateOnly.locale = formatter.locale
        dateOnly.timeZone = calendar.timeZone
        dateOnly.dateFormat = "M/d"
        let lines = events.sorted { $0.startDate < $1.startDate }.map { event in
            let when = !event.isAllDay ? formatter.string(from: event.startDate)
                : showsDate ? "\(dateOnly.string(from: event.startDate)) \(L10n.agentCalendarAllDay)" : L10n.agentCalendarAllDay
            return "- \(when) \(event.title)"
        }
        func note(_ shown: Int) -> String {
            var parts = [header(lines.count)] + lines.prefix(shown)
            if shown < lines.count { parts.append("- " + L10n.agentCalendarAgendaMore(lines.count - shown)) }
            return (parts + [instruction]).joined(separator: "\n")
        }
        var shown = lines.count
        while shown > 0, note(shown).count > noteLimit {
            shown -= 1
        }
        return note(shown)
    }

    static func dailyComponents(_ value: String) -> (hour: Int, minute: Int)? {
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0 ... 23).contains(hour), (0 ... 59).contains(minute) else { return nil }
        return (hour, minute)
    }

    /// The agent can also close this event by ID before its time if the user cancels the reminder.
    @discardableResult
    func remind(at: Date, note: String, now: Date = .now) throws -> String {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard at > now, !note.isEmpty, note.count <= Self.noteLimit else {
            throw Failure(message: "A reminder needs a future time and a note of 1 to 500 characters.")
        }
        let event = AgentEventRecord(
            id: UUID.v7().uuidString,
            agentID: agentID,
            sourceID: nil,
            key: nil,
            topic: nil,
            note: note,
            ref: nil,
            occurredAt: at,
            taskID: nil,
            handledAt: nil,
            createdAt: now
        )
        try dbQueue.write { try event.insert($0) }
        return event.id
    }

    private static func removeInvalidatedCalendarSignals(_ snapshot: AgentCalendarSnapshot, now: Date, in db: Database) throws {
        // Earlier versions reserved signals ahead of time.
        try db.execute(sql: """
        DELETE FROM agent_event_inbox WHERE handledAt IS NULL AND occurredAt>?
        AND sourceID IN (SELECT id FROM agent_event_sources WHERE kind='calendar')
        """, arguments: [now])
        // Selection invalidation applies to retained signals even while their source is paused.
        if let selected = snapshot.selectedProviders {
            let pending = try AgentEventRecord.fetchAll(db, sql: """
            SELECT e.* FROM agent_event_inbox e JOIN agent_event_sources s ON s.id=e.sourceID
            WHERE s.kind='calendar' AND e.handledAt IS NULL AND (e.key LIKE 'meeting:%' OR e.key LIKE 'daily:%' OR e.key LIKE 'weekly:%')
            """)
            for event in pending {
                if event.key?.hasPrefix("meeting:") == false {
                    if selected.isEmpty { try event.delete(db) }
                } else if let provider = Self.provider(of: event), !selected.contains(provider) {
                    try event.delete(db)
                }
            }
        }
    }

}
