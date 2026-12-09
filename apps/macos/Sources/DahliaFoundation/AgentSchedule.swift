import Foundation

/// When an agent timer adds its event: an interval, or a time on some weekdays in the current time zone.
public enum AgentSchedule: Sendable, Equatable {
    case interval(TimeInterval)
    case calendar(weekdays: [Int], hour: Int, minute: Int)

    public static func parse(_ value: String) throws -> Self {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let match = text.wholeMatch(of: /(?:every\s+)?(\d+(?:\.\d+)?)\s*(m|h|d|minutes?|hours?|days?)/) {
            let unit = String(match.2)
            let seconds = (Double(match.1) ?? 0) * (unit.hasPrefix("d") ? 86400 : unit.hasPrefix("h") ? 3600 : 60)
            guard seconds >= 900, seconds.isFinite,
                  seconds <= 31_536_000 else { throw failure("Intervals must be between 15 minutes and one year.") }
            return .interval(seconds)
        }
        let normalized = text.replacingOccurrences(of: "every hour", with: "every 1h")
        if normalized != text { return try parse(normalized) }
        if let match = text
            .wholeMatch(
                of: /(?:every\s+)?(monday|tuesday|wednesday|thursday|friday|saturday|sunday|weekdays|day|daily)\s+(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)?/
            ) {
            var hour = Int(match.2) ?? -1
            let minute = match.3.flatMap { Int($0) } ?? 0
            if let period = match.4 {
                guard (1 ... 12).contains(hour) else { throw failure("Invalid hour.") }
                hour = hour % 12 + (period == "pm" ? 12 : 0)
            }
            guard (0 ... 23).contains(hour), (0 ... 59).contains(minute) else { throw failure("Invalid time.") }
            let days = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
            let weekdays = match.1 == "weekdays" ? [2, 3, 4, 5, 6] : days.firstIndex(of: String(match.1)).map { [$0 + 1] } ?? Array(1 ... 7)
            return .calendar(weekdays: weekdays, hour: hour, minute: minute)
        }
        throw failure(
            "Unsupported schedule. Use daily at 9am, every monday 9am, weekdays at 9am, or an interval of at least 15 minutes "
                + "such as 30m or every 2h. One weekday per schedule: create one for each weekday. Weekends, monthly dates, "
                + "time zones, and cron expressions are not supported. For a single time, use remind."
        )
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "DahliaAgentLearning", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    public func next(after date: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case let .interval(seconds): date.addingTimeInterval(seconds)
        case let .calendar(weekdays, hour, minute):
            weekdays.compactMap { weekday in
                calendar.nextDate(
                    after: date,
                    matching: DateComponents(hour: hour, minute: minute, second: 0, weekday: weekday),
                    matchingPolicy: .nextTime
                )
            }.min()
        }
    }
}
