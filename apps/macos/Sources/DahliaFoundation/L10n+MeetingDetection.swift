import Foundation

public extension L10n {

    // MARK: - Meeting Detection

    static var meetingNotifications: String { String(localized: "Meeting Notifications", bundle: bundle) }
    static var meetingNotification: String { String(localized: "Meeting Notification", bundle: bundle) }
    static var meetingNotificationsDescription: String { String(
        localized: "Notify me about upcoming or detected meetings.",
        bundle: bundle
    ) }
    static var notificationPresentation: String { String(localized: "Notification Style", bundle: bundle) }
    static var notificationPresentationDescription: String { String(
        localized: "Choose where meeting notifications appear.",
        bundle: bundle
    ) }
    static var prominentPopup: String { String(localized: "Prominent Popup", bundle: bundle) }
    static var macOSNotification: String { String(localized: "macOS Notification", bundle: bundle) }
    static var notificationConditions: String { String(localized: "Notification Conditions", bundle: bundle) }
    static var notificationConditionsDescription: String { String(
        localized: "Choose when Dahlia sends a meeting notification.",
        bundle: bundle
    ) }
    static var microphoneActivityNotification: String { String(localized: "Meeting app microphone activity", bundle: bundle) }
    static var calendarEventNotification: String { String(localized: "One minute before calendar events", bundle: bundle) }
    static var calendarEventStartsInOneMinute: String { String(localized: "This event starts in one minute.", bundle: bundle) }
    static var joinAndStartRecording: String { String(localized: "Join and Start Recording", bundle: bundle) }
    static var startTranscription: String { String(localized: "Start Transcription", bundle: bundle) }
    static var meetingDetected: String { String(localized: "Meeting detected", bundle: bundle) }
    static func meetingDetectedSubtitle(_ appName: String) -> String { String(
        localized: "Meeting detected in \(appName)",
        bundle: bundle
    ) }
    static var noScreenshotsYet: String { String(localized: "No screenshots yet.", bundle: bundle) }
}
