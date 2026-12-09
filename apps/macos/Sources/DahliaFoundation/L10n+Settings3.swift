import Foundation

public extension L10n {
    static var googleCalendarClientIDMissingTitle: String { String(localized: "Google Calendar is not configured", bundle: bundle) }
    static var googleCalendarClientIDMissingMessage: String { String(
        localized: "This build of Dahlia has no Google OAuth client ID, so it can't connect Google Calendar.",
        bundle: bundle
    ) }
    static var googleCalendarSignInRequiredTitle: String { String(localized: "Connect Google Calendar", bundle: bundle) }
    static var googleCalendarScheduleSignInRequiredMessage: String { String(
        localized: "Connect Google Calendar from Settings to show your upcoming events here.",
        bundle: bundle
    ) }
    static var googleCalendarSelectionRequiredTitle: String { String(localized: "Choose calendars to show", bundle: bundle) }
    static var calendarSelectionRequiredTitle: String { googleCalendarSelectionRequiredTitle }
    static var googleCalendarSelectionRequiredMessage: String { String(
        localized: "Select at least one calendar in Settings to show events on Home.",
        bundle: bundle
    ) }
    static var calendarSelectionRequiredMessage: String { googleCalendarSelectionRequiredMessage }
    static var googleCalendarScheduleSelectionRequiredMessage: String { String(
        localized: "Select at least one calendar in Settings to show events here.",
        bundle: bundle
    ) }
    static var calendarScheduleSelectionRequiredMessage: String { googleCalendarScheduleSelectionRequiredMessage }
    static var calendarNoSourcesEnabledTitle: String { String(localized: "No calendar sources enabled", bundle: bundle) }
    static var calendarNoSourcesEnabledMessage: String { String(
        localized: "Enable at least one calendar source in Settings to show upcoming events.",
        bundle: bundle
    ) }
    static var googleCalendarNoUpcomingEventsTitle: String { String(localized: "No upcoming events", bundle: bundle) }
    static var googleCalendarNoUpcomingEventsMessage: String { String(
        localized: "There are no events in the next 7 days for the selected calendars.",
        bundle: bundle
    ) }
    static var calendarNoUpcomingEventsMessage: String { googleCalendarNoUpcomingEventsMessage }
    static var googleCalendarLoadFailedTitle: String { String(localized: "Could not load Google Calendar", bundle: bundle) }
    static var macOSCalendarLoadFailedTitle: String { String(localized: "Could not load macOS Calendar", bundle: bundle) }
    static var macOSCalendarAccessRequiredTitle: String { String(localized: "Allow macOS Calendar access", bundle: bundle) }
    static var macOSCalendarAccessRequiredMessage: String { String(
        localized: "Allow Calendar access to show upcoming events from this Mac.",
        bundle: bundle
    ) }
    static var macOSCalendarAllowAccess: String { String(localized: "Allow Access", bundle: bundle) }
    static var macOSCalendarAccessDeniedTitle: String { String(localized: "macOS Calendar access is denied", bundle: bundle) }
    static var macOSCalendarAccessDeniedMessage: String { String(
        localized: "Allow Dahlia to access Calendars in System Settings > Privacy & Security > Calendars.",
        bundle: bundle
    ) }
    static var macOSCalendarAccessGranted: String { String(localized: "Calendar access granted", bundle: bundle) }
    static var macOSCalendarAccessNotGranted: String { String(localized: "Calendar access not granted", bundle: bundle) }
    static var macOSCalendarConnectDescription: String { String(
        localized: "Allow access to load your upcoming schedule from Calendar.",
        bundle: bundle
    ) }
    static var macOSCalendarConnected: String { String(localized: "macOS Calendar connected", bundle: bundle) }
    static var macOSCalendarUnexpectedError: String { String(localized: "Unexpected response from macOS Calendar", bundle: bundle) }
    static var macOSCalendarUntitledCalendar: String { String(localized: "Untitled calendar", bundle: bundle) }
    static var macOSCalendarUntitledEvent: String { String(localized: "Untitled event", bundle: bundle) }
    static var googleCalendarMissingPresentingWindow: String { String(
        localized: "No window is available to present Google sign-in.",
        bundle: bundle
    ) }
    static var googleAccountNoPreviousSession: String { String(localized: "No previous Google session was found.", bundle: bundle) }
    static var googleAccountAuthorizationTimedOut: String { String(
        localized: "Google sign-in timed out. Please try again.",
        bundle: bundle
    ) }
    static var googleCalendarClientSecretMissingMessage: String { String(
        localized: "This Google OAuth client requires a client secret, which this build of Dahlia doesn't include.",
        bundle: bundle
    ) }
    static var googleAccountClientIDMissingMessage: String { String(
        localized: "This build of Dahlia has no Google OAuth client ID, so it can't connect Google services.",
        bundle: bundle
    ) }
    static var googleAccountClientSecretMissingMessage: String { googleCalendarClientSecretMissingMessage }
    static var googleCalendarKeychainConfigurationMessage: String { String(
        localized: "Google sign-in could not access Keychain. Rebuild the app with ./scripts/run-dev.sh so it is code signed with the required Keychain entitlements.",
        bundle: bundle
    ) }
    static var googleAccountKeychainConfigurationMessage: String { googleCalendarKeychainConfigurationMessage }
    static var googleCalendarUnknownAccount: String { String(localized: "Google Account", bundle: bundle) }
    static var googleAccountUnknown: String { googleCalendarUnknownAccount }
    static var googleAccountMissingPresentingWindow: String { googleCalendarMissingPresentingWindow }
    static var googleAccountUnexpectedResponse: String { String(localized: "Unexpected response from Google", bundle: bundle) }
    static func googleAccountHTTPError(_ code: Int, _ detail: String) -> String { String(
        localized: "Google HTTP \(code): \(detail)",
        bundle: bundle
    ) }
    static var googleAccountConnectedWithoutCalendar: String { String(
        localized: "Google account connected, but Calendar access has not been granted yet.",
        bundle: bundle
    ) }
    static var googleCalendarUntitledEvent: String { String(localized: "Untitled event", bundle: bundle) }
    static var googleCalendarUnexpectedResponse: String { String(localized: "Unexpected response from Google Calendar", bundle: bundle) }
    static func googleCalendarHTTPError(_ code: Int, _ detail: String) -> String { String(
        localized: "Google Calendar HTTP \(code): \(detail)",
        bundle: bundle
    ) }
    static var googleCalendarOpenDatabricksConnectionPage: String { String(
        localized: "Open Connection Page in Databricks",
        bundle: bundle
    ) }
    static var googleDatabricksReauthenticationRequired: String { String(
        localized: "Google rejected the credentials stored in Databricks. Open the connection page in Settings, revoke the credentials, sign in with Google again, then reconnect in Dahlia.",
        bundle: bundle
    ) }
    static func googleCalendarDatabricksProxyError(_ message: String) -> String { String(
        localized: "Databricks connection: \(message)",
        bundle: bundle
    ) }
    static func googleCalendarInvalidDate(_ value: String) -> String { String(
        localized: "Could not parse Google Calendar date: \(value)",
        bundle: bundle
    ) }
}
