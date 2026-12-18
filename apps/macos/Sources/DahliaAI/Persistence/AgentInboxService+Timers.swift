import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package struct AgentTimerPreset: Equatable, Sendable {
    package let name: String
    package let schedule: String
    package let note: String

    package init(name: String, schedule: String, note: String) {
        self.name = name
        self.schedule = schedule
        self.note = note
    }

    func timer(agentID: String, now: Date) throws -> AgentTimerRecord {
        let note = try AgentInboxService.timerNote(note)
        return try AgentTimerRecord(
            id: UUID.v7().uuidString, agentID: agentID, name: AgentInboxService.timerName(name.nilIfBlank ?? note),
            schedule: AgentInboxService.timerSchedule(schedule), note: note, enabled: true,
            lastFiredAt: now, lastFireDate: nil, createdAt: now, updatedAt: now
        )
    }
}

/// The timer's existing note is the exact prompt. A fire commits its run and receipt together.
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
        let timer = try AgentTimerPreset(name: name, schedule: schedule, note: note).timer(agentID: agentID, now: now)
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

    /// Accepted runs keep their prompt and history.
    func removeTimer(id: String) throws {
        let timer = try timer(id)
        try dbQueue.write { _ = try timer.delete($0) }
    }

    /// Queues its prompt now, outside its schedule, which stays as it was.
    @discardableResult
    func runTimer(id: String, now: Date = .now) throws -> String {
        try dbQueue.write { db in
            guard let timer = try AgentTimerRecord.fetchOne(db, key: id), timer.agentID == agentID else {
                throw Failure(message: "Schedule not found.")
            }
            return try Self.enqueue(timer, now: now, in: db)
        }
    }

    /// Combine missed occurrences into one run per timer.
    @discardableResult
    func fireTimers(now: Date = .now, calendar: Calendar = .current) throws -> Int {
        let calendar = Self.schedulingCalendar(calendar)
        return try dbQueue.write { db in
            var fired = 0
            for var timer in try AgentTimerRecord.fetchAll(db, sql: "SELECT * FROM agent_timers WHERE enabled=1") {
                guard let schedule = try? AgentSchedule.parse(timer.schedule),
                      let occurrence = Self.dueOccurrence(timer, schedule: schedule, now: now, calendar: calendar) else { continue }
                _ = try Self.enqueue(timer, now: now, in: db)
                timer.lastFiredAt = now
                if case .calendar = schedule { timer.lastFireDate = Self.localDate(occurrence, calendar: calendar) }
                try timer.update(db)
                fired += 1
            }
            return fired
        }
    }

    /// When it next queues its prompt in the current time zone, for the user to see; nil when paused or unreadable.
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

    private static func enqueue(_ timer: AgentTimerRecord, now: Date, in db: Database) throws -> String {
        let threadID = try thread(agentID: timer.agentID, now: now, in: db)
        let id = try AgentDirectoryStore.queueAgentRun(threadID: threadID, prompt: timer.note, now: now, in: db).uuidString
        let ref = try text(.object([
            "schedule_id": .string(timer.id), "name": .string(timer.name), "schedule": .string(timer.schedule),
            "run_id": .string(id), "thread_id": .string(threadID),
        ]))
        try AgentEventRecord(
            id: id, agentID: timer.agentID, key: "timer:" + timer.id, topic: "timer:" + timer.id,
            note: timer.note, ref: ref, occurredAt: now, handledAt: now, createdAt: now
        ).insert(db)
        return id
    }

    static func timerName(_ name: String) throws -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw Failure(message: "A schedule needs a name.") }
        return String(name.prefix(timerNameLimit))
    }

    static func timerNote(_ note: String) throws -> String {
        guard note.nilIfBlank != nil, note.count <= noteLimit else { throw Failure(message: "A schedule needs a note of 1 to 500 characters.") }
        return note
    }

    static func timerSchedule(_ schedule: String) throws -> String {
        let schedule = schedule.trimmingCharacters(in: .whitespacesAndNewlines)
        do { _ = try AgentSchedule.parse(schedule) } catch { throw Failure(message: error.localizedDescription) }
        return schedule
    }
}
