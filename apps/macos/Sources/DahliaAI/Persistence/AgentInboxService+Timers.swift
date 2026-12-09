import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// An agent's repeating schedules. Each adds one event to its agent's inbox when its time comes; the agent decides what
/// to do with it, as with any event. No event is added ahead of its time, so pausing or deleting cancels nothing.
package extension AgentInboxService {
    static let timerNameLimit = 80

    func timers() throws -> [AgentTimerRecord] {
        try dbQueue.read {
            try AgentTimerRecord.fetchAll(
                $0, sql: "SELECT * FROM agent_timers WHERE agentID=? ORDER BY createdAt, id", arguments: [agentID]
            )
        }
    }

    /// Another agent's timer does not exist for this one.
    func timer(_ id: String) throws -> AgentTimerRecord {
        guard let timer = try dbQueue.read({ try AgentTimerRecord.fetchOne($0, key: id) }), timer.agentID == agentID else {
            throw Failure(message: "Schedule not found. List your schedules first.")
        }
        return timer
    }

    @discardableResult
    func createTimer(name: String, schedule: String, note: String, now: Date = .now) throws -> AgentTimerRecord {
        let note = try Self.timerNote(note)
        let timer = try AgentTimerRecord(
            id: UUID.v7().uuidString, agentID: agentID, name: Self.timerName(name.nilIfBlank ?? note), schedule: Self.timerSchedule(schedule),
            note: note, enabled: true, lastFiredAt: now, lastFireDate: nil, createdAt: now, updatedAt: now
        )
        try dbQueue.write { try timer.insert($0) }
        return timer
    }

    /// A new schedule starts again from now, as a new timer does; a new name or note keeps when it last fired.
    @discardableResult
    func updateTimer(id: String, name: String?, schedule: String?, note: String?, now: Date = .now) throws -> AgentTimerRecord {
        var timer = try timer(id)
        if let name { timer.name = try Self.timerName(name) }
        if let note { timer.note = try Self.timerNote(note) }
        if let schedule {
            timer.schedule = try Self.timerSchedule(schedule)
            (timer.lastFiredAt, timer.lastFireDate) = (now, nil)
        }
        timer.updatedAt = now
        let saved = timer
        try dbQueue.write { try saved.update($0) }
        return saved
    }

    /// Resuming starts again from now: the times it was paused through are not added afterwards.
    @discardableResult
    func setTimerEnabled(id: String, enabled: Bool, now: Date = .now) throws -> AgentTimerRecord {
        var timer = try timer(id)
        guard timer.enabled != enabled else { return timer }
        timer.enabled = enabled
        if enabled { (timer.lastFiredAt, timer.lastFireDate) = (now, nil) }
        timer.updatedAt = now
        let saved = timer
        try dbQueue.write { try saved.update($0) }
        return saved
    }

    /// Events it already added stay for the agent to decide on.
    func removeTimer(id: String) throws {
        let timer = try timer(id)
        try dbQueue.write { _ = try timer.delete($0) }
    }

    /// Adds its event now, outside its schedule, which stays as it was.
    @discardableResult
    func runTimer(id: String, now: Date = .now) throws -> String {
        let event = try Self.event(for: timer(id), now: now)
        try dbQueue.write { try event.insert($0) }
        return event.id
    }

    /// Every agent's enabled timers whose time has come add one event each: after the app was closed or paused, only the
    /// latest missed time. Housekeeping calls it on an inbox without an agent.
    @discardableResult
    func fireTimers(now: Date = .now, calendar: Calendar = .current) throws -> Int {
        let calendar = Self.schedulingCalendar(calendar)
        return try dbQueue.write { db in
            var fired = 0
            for var timer in try AgentTimerRecord.fetchAll(db, sql: "SELECT * FROM agent_timers WHERE enabled=1") {
                guard let schedule = try? AgentSchedule.parse(timer.schedule),
                      let occurrence = Self.dueOccurrence(timer, schedule: schedule, now: now, calendar: calendar) else { continue }
                try Self.event(for: timer, now: now).insert(db)
                timer.lastFiredAt = now
                if case .calendar = schedule { timer.lastFireDate = Self.localDate(occurrence, calendar: calendar) }
                try timer.update(db)
                fired += 1
            }
            return fired
        }
    }

    /// When it next adds its event in the current time zone, for the user to see; nil when paused or unreadable.
    static func nextFire(_ timer: AgentTimerRecord, now: Date = .now, calendar: Calendar = .current) -> Date? {
        let calendar = schedulingCalendar(calendar)
        guard timer.enabled, let schedule = try? AgentSchedule.parse(timer.schedule) else { return nil }
        if dueOccurrence(timer, schedule: schedule, now: now, calendar: calendar) != nil { return now }
        guard case .calendar = schedule else { return max(schedule.next(after: timer.lastFiredAt, calendar: calendar) ?? now, now) }
        guard let after = occurrenceBaseline(timer, calendar: calendar) else { return nil }
        return schedule.next(after: max(now, after), calendar: calendar)
    }

    /// The time the timer is due for, or nil when it is not due. For a weekday and time, the latest occurrence at or before
    /// now in the current time zone, unless it came before the timer last fired or on a local date it already fired, as
    /// after flying west.
    static func dueOccurrence(_ timer: AgentTimerRecord, schedule: AgentSchedule, now: Date, calendar: Calendar) -> Date? {
        let calendar = schedulingCalendar(calendar)
        switch schedule {
        case let .interval(seconds):
            return now >= timer.lastFiredAt.addingTimeInterval(seconds) ? now : nil
        case let .calendar(weekdays, hour, minute):
            let latest = weekdays.compactMap { weekday in
                calendar.nextDate(
                    after: now.addingTimeInterval(1),
                    matching: DateComponents(hour: hour, minute: minute, second: 0, weekday: weekday),
                    matchingPolicy: .nextTime,
                    direction: .backward
                )
            }.max()
            guard let latest, latest <= now,
                  let after = occurrenceBaseline(timer, calendar: calendar), latest > after else { return nil }
            return latest
        }
    }

    private static func occurrenceBaseline(_ timer: AgentTimerRecord, calendar: Calendar) -> Date? {
        guard let day = timer.lastFireDate else { return timer.lastFiredAt }
        guard let start = startOfFollowingDay(day, calendar: calendar) else { return nil }
        // Matching times have whole seconds; include midnight at the start of the first eligible day.
        return max(timer.lastFiredAt, start.addingTimeInterval(-1))
    }

    static func localDate(_ date: Date, calendar: Calendar) -> String {
        let day = schedulingCalendar(calendar).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }

    /// A civil day keeps its identity when the user changes their display calendar; only the time zone follows them.
    private static func schedulingCalendar(_ calendar: Calendar) -> Calendar {
        var stable = Calendar(identifier: .gregorian)
        stable.timeZone = calendar.timeZone
        return stable
    }

    private static func startOfFollowingDay(_ day: String, calendar: Calendar) -> Date? {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        guard let date = try? Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day().parse(day),
              let next = utc.date(byAdding: .day, value: 1, to: date) else { return nil }
        // Advance the civil date before applying the new zone, which may have skipped that date (e.g. Apia).
        return calendar.date(from: utc.dateComponents([.year, .month, .day], from: next))
    }

    /// The topic names the timer, so `inbox_read` hints at the task an earlier run of it still has open.
    private static func event(for timer: AgentTimerRecord, now: Date) throws -> AgentEventRecord {
        let ref = try String(decoding: JSONEncoder().encode(["schedule_id": timer.id, "name": timer.name, "schedule": timer.schedule]), as: UTF8.self)
        return AgentEventRecord(
            id: UUID.v7().uuidString, agentID: timer.agentID, sourceID: nil, key: "timer:" + timer.id, topic: "timer:" + timer.id,
            note: timer.note, ref: ref, occurredAt: now, taskID: nil, handledAt: nil, createdAt: now
        )
    }

    static func timerName(_ name: String) throws -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw Failure(message: "A schedule needs a name.") }
        return String(name.prefix(timerNameLimit))
    }

    static func timerNote(_ note: String) throws -> String {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty, note.count <= noteLimit else { throw Failure(message: "A schedule needs a note of 1 to 500 characters.") }
        return note
    }

    static func timerSchedule(_ schedule: String) throws -> String {
        let schedule = schedule.trimmingCharacters(in: .whitespacesAndNewlines)
        do { _ = try AgentSchedule.parse(schedule) } catch { throw Failure(message: error.localizedDescription) }
        return schedule
    }
}
