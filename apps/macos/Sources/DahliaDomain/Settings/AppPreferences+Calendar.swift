import DahliaFoundation
import Foundation

package extension AppPreferences {

    // MARK: - 会議検出設定

    var meetingDetectionEnabled: Bool {
        get { preferences.value(for: PreferenceKeys.meetingDetectionEnabled, default: true) }
        set { preferences.set(newValue, for: PreferenceKeys.meetingDetectionEnabled) }
    }

    var microphoneMeetingNotificationsEnabled: Bool {
        get { preferences.value(for: PreferenceKeys.microphoneMeetingNotificationsEnabled, default: true) }
        set { preferences.set(newValue, for: PreferenceKeys.microphoneMeetingNotificationsEnabled) }
    }

    var calendarEventMeetingNotificationsEnabled: Bool {
        get { preferences.value(for: PreferenceKeys.calendarEventMeetingNotificationsEnabled, default: false) }
        set { preferences.set(newValue, for: PreferenceKeys.calendarEventMeetingNotificationsEnabled) }
    }

    var meetingNotificationPresentationRawValue: String {
        get { preferences.value(
            for: PreferenceKeys.meetingNotificationPresentationRawValue,
            default: MeetingNotificationPresentation.defaultValue.rawValue
        )
        }
        set { preferences.set(newValue, for: PreferenceKeys.meetingNotificationPresentationRawValue) }
    }

    var meetingNotificationPresentation: MeetingNotificationPresentation {
        get { MeetingNotificationPresentation(storedRawValue: meetingNotificationPresentationRawValue) }
        set { meetingNotificationPresentationRawValue = newValue.rawValue }
    }

    // MARK: - 録音設定

    var automaticMeetingEndRecordingStopEnabled: Bool {
        get { preferences.value(for: PreferenceKeys.automaticMeetingEndRecordingStopEnabled, default: false) }
        set { preferences.set(newValue, for: PreferenceKeys.automaticMeetingEndRecordingStopEnabled) }
    }

    // MARK: - カレンダー設定

    var includesAllDayCalendarEvents: Bool {
        get { preferences.value(for: PreferenceKeys.includesAllDayCalendarEvents, default: false) }
        set { preferences.set(newValue, for: PreferenceKeys.includesAllDayCalendarEvents) }
    }

    var includesCalendarEventsWithoutOtherAttendees: Bool {
        get { preferences.value(for: PreferenceKeys.includesCalendarEventsWithoutOtherAttendees, default: true) }
        set { preferences.set(newValue, for: PreferenceKeys.includesCalendarEventsWithoutOtherAttendees) }
    }

    var includesCalendarEventsWithoutConferenceURI: Bool {
        get { preferences.value(for: PreferenceKeys.includesCalendarEventsWithoutConferenceURI, default: true) }
        set { preferences.set(newValue, for: PreferenceKeys.includesCalendarEventsWithoutConferenceURI) }
    }

    var includesUnconfirmedCalendarEvents: Bool {
        get { preferences.value(for: PreferenceKeys.includesUnconfirmedCalendarEvents, default: false) }
        set { preferences.set(newValue, for: PreferenceKeys.includesUnconfirmedCalendarEvents) }
    }

    var includesDeclinedCalendarEvents: Bool {
        get { preferences.value(for: PreferenceKeys.includesDeclinedCalendarEvents, default: false) }
        set { preferences.set(newValue, for: PreferenceKeys.includesDeclinedCalendarEvents) }
    }

    var includesOutOfOfficeCalendarEvents: Bool {
        get { preferences.value(for: PreferenceKeys.includesOutOfOfficeCalendarEvents, default: false) }
        set { preferences.set(newValue, for: PreferenceKeys.includesOutOfOfficeCalendarEvents) }
    }

    var menuBarCalendarEnabled: Bool {
        get { preferences.value(for: PreferenceKeys.menuBarCalendarEnabled, default: true) }
        set { preferences.set(newValue, for: PreferenceKeys.menuBarCalendarEnabled) }
    }

    var menuBarCalendarShowsEventTitle: Bool {
        get { preferences.value(for: PreferenceKeys.menuBarCalendarShowsEventTitle, default: true) }
        set { preferences.set(newValue, for: PreferenceKeys.menuBarCalendarShowsEventTitle) }
    }

    var menuBarCalendarShowsCountdown: Bool {
        get { preferences.value(for: PreferenceKeys.menuBarCalendarShowsCountdown, default: true) }
        set { preferences.set(newValue, for: PreferenceKeys.menuBarCalendarShowsCountdown) }
    }

    var defaultMeetingLinkOpenTargetRawValue: String {
        get { preferences.value(for: PreferenceKeys.defaultMeetingLinkOpenTargetRawValue, default: MeetingLinkOpenTarget.systemDefault.rawValue) }
        set { preferences.set(newValue, for: PreferenceKeys.defaultMeetingLinkOpenTargetRawValue) }
    }

    var googleMeetMeetingLinkOpenTargetRawValue: String {
        get {
            preferences.value(for: PreferenceKeys.googleMeetMeetingLinkOpenTargetRawValue, default: MeetingLinkOpenTarget.inheritGlobal.rawValue)
        }
        set { preferences.set(newValue, for: PreferenceKeys.googleMeetMeetingLinkOpenTargetRawValue) }
    }

    var zoomMeetingLinkOpenTargetRawValue: String {
        get { preferences.value(for: PreferenceKeys.zoomMeetingLinkOpenTargetRawValue, default: MeetingLinkOpenTarget.inheritGlobal.rawValue) }
        set { preferences.set(newValue, for: PreferenceKeys.zoomMeetingLinkOpenTargetRawValue) }
    }

    var teamsMeetingLinkOpenTargetRawValue: String {
        get { preferences.value(for: PreferenceKeys.teamsMeetingLinkOpenTargetRawValue, default: MeetingLinkOpenTarget.inheritGlobal.rawValue) }
        set { preferences.set(newValue, for: PreferenceKeys.teamsMeetingLinkOpenTargetRawValue) }
    }

    var slackMeetingLinkOpenTargetRawValue: String {
        get { preferences.value(for: PreferenceKeys.slackMeetingLinkOpenTargetRawValue, default: MeetingLinkOpenTarget.inheritGlobal.rawValue) }
        set { preferences.set(newValue, for: PreferenceKeys.slackMeetingLinkOpenTargetRawValue) }
    }

    var calendarEventFilter: CalendarEventFilter {
        CalendarEventFilter(
            includesAllDayEvents: includesAllDayCalendarEvents,
            includesEventsWithoutOtherAttendees: includesCalendarEventsWithoutOtherAttendees,
            includesEventsWithoutConferenceURI: includesCalendarEventsWithoutConferenceURI,
            includesUnconfirmedEvents: includesUnconfirmedCalendarEvents,
            includesDeclinedEvents: includesDeclinedCalendarEvents,
            includesOutOfOfficeEvents: includesOutOfOfficeCalendarEvents
        )
    }

    var defaultMeetingLinkOpenTarget: MeetingLinkOpenTarget {
        get {
            let target = MeetingLinkOpenTarget(rawValue: defaultMeetingLinkOpenTargetRawValue) ?? .systemDefault
            return target == .inheritGlobal ? .systemDefault : target
        }
        set {
            defaultMeetingLinkOpenTargetRawValue = newValue == .inheritGlobal
                ? MeetingLinkOpenTarget.systemDefault.rawValue
                : newValue.rawValue
        }
    }

    func meetingLinkOpenTarget(for service: MeetingLinkService) -> MeetingLinkOpenTarget {
        MeetingLinkOpenTarget(rawValue: meetingLinkOpenTargetRawValue(for: service)) ?? .inheritGlobal
    }

    func setMeetingLinkOpenTarget(_ target: MeetingLinkOpenTarget, for service: MeetingLinkService) {
        let rawValue = target.rawValue
        switch service {
        case .googleMeet: googleMeetMeetingLinkOpenTargetRawValue = rawValue
        case .zoom: zoomMeetingLinkOpenTargetRawValue = rawValue
        case .teams: teamsMeetingLinkOpenTargetRawValue = rawValue
        case .slack: slackMeetingLinkOpenTargetRawValue = rawValue
        }
    }

    func normalizeMeetingLinkOpenTargets() {
        let normalizedDefaultRawValue = defaultMeetingLinkOpenTarget.rawValue
        if defaultMeetingLinkOpenTargetRawValue != normalizedDefaultRawValue {
            defaultMeetingLinkOpenTargetRawValue = normalizedDefaultRawValue
        }
        for service in MeetingLinkService.allCases {
            let normalizedTarget = meetingLinkOpenTarget(for: service)
            if meetingLinkOpenTargetRawValue(for: service) != normalizedTarget.rawValue {
                setMeetingLinkOpenTarget(normalizedTarget, for: service)
            }
        }
    }

    func meetingLinkOpenTargetRawValue(for service: MeetingLinkService) -> String {
        switch service {
        case .googleMeet: googleMeetMeetingLinkOpenTargetRawValue
        case .zoom: zoomMeetingLinkOpenTargetRawValue
        case .teams: teamsMeetingLinkOpenTargetRawValue
        case .slack: slackMeetingLinkOpenTargetRawValue
        }
    }

    nonisolated static func migrateCalendarEventFilterSettings(in userDefaults: PreferencesAccess) {
        let keyPairs = [
            (legacy: "excludeAllDayCalendarEvents", current: "includesAllDayCalendarEvents"),
            (legacy: "excludeCalendarEventsWithoutOtherAttendees", current: "includesCalendarEventsWithoutOtherAttendees"),
            (legacy: "excludeCalendarEventsWithoutConferenceURI", current: "includesCalendarEventsWithoutConferenceURI"),
            (legacy: "excludeDeclinedCalendarEvents", current: "includesDeclinedCalendarEvents"),
            (legacy: "excludeOutOfOfficeCalendarEvents", current: "includesOutOfOfficeCalendarEvents"),
        ]

        for keyPair in keyPairs where userDefaults.optionalValue(for: PreferenceKey<Any>(keyPair.current)) == nil {
            guard userDefaults.optionalValue(for: PreferenceKey<Any>(keyPair.legacy)) != nil else { continue }
            userDefaults.set(!userDefaults.bool(for: PreferenceKey(keyPair.legacy)), for: PreferenceKey(keyPair.current))
        }
    }

    /// The open account's calendar sources. An account that has not chosen yet keeps the choice this Mac made before
    /// sources became per account (`enabledCalendarSources`, or the older single `calendarSource`).
    var enabledCalendarSources: Set<CalendarSource> {
        get { preferences.read { Self.enabledCalendarSources(in: $0) } }
        set {
            preferences.set(Self.encodeCalendarSources(newValue), for: CalendarSource.accountEnabledSourcesUserDefaultsKey)
        }
    }

    nonisolated static func enabledCalendarSources(in defaults: PreferencesAccess) -> Set<CalendarSource> {
        CalendarPreferences.enabledSources(in: defaults)
    }

    func isCalendarSourceEnabled(_ source: CalendarSource) -> Bool {
        enabledCalendarSources.contains(source)
    }

    func setCalendarSource(_ source: CalendarSource, isEnabled: Bool) {
        var sources = enabledCalendarSources
        if isEnabled {
            sources.insert(source)
        } else {
            sources.remove(source)
        }
        enabledCalendarSources = sources
    }

    nonisolated static func decodeCalendarSources(from json: String) -> Set<CalendarSource>? {
        CalendarPreferences.decodeSources(json)
    }

    nonisolated static func encodeCalendarSources(_ sources: Set<CalendarSource>) -> String {
        CalendarPreferences.encodeSources(sources)
    }

}
