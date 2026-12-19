import DahliaAI
import DahliaFoundation
import Foundation

/// The gallery and imported definitions share exactly the same package format.
package struct AgentTemplate: Identifiable, Sendable, Equatable {
    package let package: AgentPackage
    package var id: String { package.definition.id }
    package var name: String { package.definition.name }
    package var avatar: String { package.definition.avatar }
    package var color: String { package.definition.color }
    package var soul: String { package.soul }
    package var summary: String { package.definition.summary.localized }
    package var workerDeniedTools: [String] { package.definition.workerDeniedTools }
    package var requiresWorkspace: Bool { package.definition.requiresWorkspace }
    package var sources: [AgentSourcePreset] { package.definition.sources.map { entry in
        var source = AgentPackage.sourceRecord(entry)
        source.enabled = true
        return .configured(source)
    } }
    package var timer: AgentTimerPreset? { timers.first }
    package var timers: [AgentTimerPreset] {
        package.definition.schedules.map { .init(name: $0.name.localized, schedule: $0.schedule, note: $0.prompt.localized) }
    }

    package var sourceSummary: String {
        package.definition.sources.map { source in
            let detail: String
            switch source.kind {
            case "calendar":
                var notices = source.leadHours.map { [L10n.agentCalendarBeforeHours($0)] } ?? []
                if let time = source.dailyAt { notices.append(L10n.agentPackageScheduleAt(L10n.agentPackageScheduleDaily, time)) }
                if let time = source.options.weeklyAt, let day = source.options.weekday, (1 ... 7).contains(day) {
                    let name = Locale(identifier: L10n.languageCode).calendar.weekdaySymbols[day - 1]
                    notices.append(L10n.agentPackageScheduleAt(L10n.agentPackageScheduleWeekly(name), time))
                }
                detail = notices.joined(separator: " · ")
            case "meeting":
                detail = DahliaBotPanelModel.meetingSummary(start: source.options.meetingStarted == true, end: source.options.meetingEnded == true)
            default: detail = ""
            }
            return [source.name, detail].filter { !$0.isEmpty }.joined(separator: " · ")
        }.joined(separator: "\n")
    }

    func scheduleSummary(locale: Locale) -> String {
        timers.map { timer in
            guard let schedule = try? AgentSchedule.parse(timer.schedule) else { return timer.schedule }
            switch schedule {
            case let .interval(seconds):
                let duration = Duration.seconds(seconds).formatted(.units(allowed: [.days, .hours, .minutes], width: .wide).locale(locale))
                return L10n.agentPackageScheduleEvery(duration)
            case let .calendar(weekdays, hour, minute):
                let days: String = if weekdays.count == 7 {
                    L10n.agentPackageScheduleDaily
                } else if weekdays == [2, 3, 4, 5, 6] {
                    L10n.agentPackageScheduleWeekdays
                } else {
                    L10n.agentPackageScheduleWeekly(weekdays.map { locale.calendar.weekdaySymbols[$0 - 1] }.joined(separator: ", "))
                }
                let clock = DateFormatter()
                clock.locale = locale
                clock.timeZone = TimeZone(secondsFromGMT: 0)
                clock.setLocalizedDateFormatFromTemplate("jmm")
                let time = Date(timeIntervalSince1970: Double(hour * 3600 + minute * 60))
                return L10n.agentPackageScheduleAt(days, clock.string(from: time))
            }
        }.joined(separator: "\n")
    }

    package static let all: [Self] = (try? AgentPackage.bundled().map { Self(package: $0) }) ?? []
    package static var supervisor: Self { builtin("supervisor") }
    package static var meetingPrep: Self { builtin("meeting-prep") }
    package static var meetingFollowUp: Self { builtin("meeting-follow-up") }
    package static var actionItemTracker: Self { builtin("action-item-tracker") }
    package static var accountAnalyst: Self { builtin("account-analyst") }
    private static func builtin(_ id: String) -> Self {
        guard let template = all.first(where: { $0.id == id }) else { preconditionFailure("Missing agent definition: \(id)") }
        return template
    }
}
