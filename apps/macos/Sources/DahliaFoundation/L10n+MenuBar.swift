import Foundation

public extension L10n {

    // MARK: - Menu Bar

    static var menuBarStartRecording: String { String(localized: "Start Recording", bundle: bundle) }
    static var menuBarStopRecording: String { String(localized: "Stop Recording", bundle: bundle) }
    static var menuBarOpenDahlia: String { String(localized: "Open Dahlia", bundle: bundle) }
    static var menuBarShowLiveSubtitles: String { String(localized: "Live Subtitles", bundle: bundle) }
    static var settingsMenuItem: String { String(localized: "Settings...", bundle: bundle) }
    static var menuBarQuitDahlia: String { String(localized: "Quit Dahlia", bundle: bundle) }
    static var menuBarCalendar: String { String(localized: "Menu Bar Calendar", bundle: bundle) }
    static var menuBarCalendarDescription: String { String(
        localized: "Choose which event details appear in the menu bar. It shows events from the calendars chosen under Account > Calendar, filtered on the Event Display tab.",
        bundle: bundle
    ) }
    static var menuBarCalendarDisplay: String { String(localized: "Show today's events", bundle: bundle) }
    static var menuBarCalendarDisplayDescription: String { String(
        localized: "Show ongoing and upcoming events in the menu bar menu.",
        bundle: bundle
    ) }
    static var menuBarCalendarEventTitle: String { String(localized: "Event title", bundle: bundle) }
    static var menuBarCalendarEventTitleDescription: String { String(
        localized: "Show the current or next event title in the menu bar.",
        bundle: bundle
    ) }
    static var menuBarCalendarCountdown: String { String(localized: "Time remaining", bundle: bundle) }
    static var menuBarCalendarCountdownDescription: String { String(
        localized: "Show the time until the event starts or ends.",
        bundle: bundle
    ) }
    static var meetingLinkApplications: String { String(localized: "Meeting Link Apps", bundle: bundle) }
    static var meetingLinkApplicationsDescription: String { String(
        localized: "Choose the default app Dahlia uses for meeting links. Service overrides fall back to this setting; if an app is unavailable, Dahlia uses the default web browser.",
        bundle: bundle
    ) }
    static var meetingLinkServiceOverrides: String { String(localized: "Service Overrides", bundle: bundle) }
    static var meetingLinkServiceOverridesDescription: String { String(
        localized: "Override the default only for selected meeting services.",
        bundle: bundle
    ) }
    static var allMeetingLinks: String { String(localized: "All meeting links", bundle: bundle) }
    static var useAllMeetingLinksSetting: String { String(localized: "Use all meeting links setting", bundle: bundle) }
    static var defaultWebBrowser: String { String(localized: "Default web browser", bundle: bundle) }
    static var loadingMeetingLinkApplications: String { String(localized: "Finding installed apps…", bundle: bundle) }
    static func selectedApplicationUnavailable(_ bundleIdentifier: String) -> String {
        String(
            format: String(localized: "Selected app unavailable (%@)", bundle: bundle),
            locale: .current,
            bundleIdentifier
        )
    }

    static var googleMeet: String { String(localized: "Google Meet", bundle: bundle) }
    static var zoom: String { String(localized: "Zoom", bundle: bundle) }
    static var microsoftTeams: String { String(localized: "Microsoft Teams", bundle: bundle) }
    static var slack: String { String(localized: "Slack", bundle: bundle) }
    static var menuBarNoMoreEventsToday: String { String(localized: "No more events today", bundle: bundle) }
    static var menuBarNoEvents: String { String(localized: "No events", bundle: bundle) }
    static var menuBarOpenCalendarSettings: String { String(localized: "Open Calendar Settings", bundle: bundle) }
    static var menuBarInProgress: String { String(localized: "In progress", bundle: bundle) }
    static var menuBarStartingSoon: String { String(localized: "Starting soon", bundle: bundle) }
    static var menuBarEndingSoon: String { String(localized: "Ending soon", bundle: bundle) }

    static func menuBarStartsIn(_ duration: String) -> String {
        String(localized: "Starts in \(duration)", bundle: bundle)
    }

    static func menuBarEndsIn(_ duration: String) -> String {
        String(localized: "Ends in \(duration)", bundle: bundle)
    }

    static func menuBarHoursAndMinutes(_ hours: Int, _ minutes: Int) -> String {
        String(localized: "\(hours) hr \(minutes) min", bundle: bundle)
    }

    static func menuBarHours(_ hours: Int) -> String {
        String(localized: "\(hours) hr", bundle: bundle)
    }

    static func menuBarMinutes(_ minutes: Int) -> String {
        String(localized: "\(minutes) min", bundle: bundle)
    }

    static func joinMeetingService(_ service: String) -> String {
        String(format: String(localized: "Join %@", bundle: bundle), locale: .current, service)
    }

    static var calendarOpenInCalendar: String { String(localized: "Open in Calendar", bundle: bundle) }
    static var menuBarEventDetails: String { String(localized: "Event Details", bundle: bundle) }
    static var calendarAttending: String { String(localized: "Attending", bundle: bundle) }
}
