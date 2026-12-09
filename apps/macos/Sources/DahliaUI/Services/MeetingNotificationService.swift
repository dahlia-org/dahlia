import DahliaCalendar
import DahliaFoundation
import Foundation
@preconcurrency import UserNotifications

/// ミーティング通知を選択された表示形式で提示し、通知アクションをアプリ内の録音処理へ中継する。
@MainActor
package final class MeetingNotificationService: NSObject {
    package nonisolated static let payloadKey = "dahliaDetectedMeeting"
    let settings: AppSettings

    package init(settings: AppSettings = AppSettings()) {
        self.settings = settings
        popupPresenter = MeetingNotificationPopupPresenter(preferences: settings.preferences)
        super.init()
    }

    private static let microphoneCategoryIdentifier = "dahlia.meeting.microphone"
    private static let calendarCategoryIdentifier = "dahlia.meeting.calendar"
    private static let calendarJoinCategoryIdentifier = "dahlia.meeting.calendar.join"
    private static let startRecordingActionIdentifier = "dahlia.meeting.start-recording"
    private static let joinAndStartRecordingActionIdentifier = "dahlia.meeting.join-and-start-recording"
    private static let calendarRequestPrefix = "dahlia.meeting.calendar.request."
    private static let microphoneRequestPrefix = "dahlia.meeting.microphone.request."
    private static let threadIdentifier = "dahlia.meeting"
    /// システムの保留通知数には上限があるため、直近の予定を優先して余裕を残す。
    static let maximumScheduledCalendarNotifications = 50

    lazy var notificationCenter = UNUserNotificationCenter.current()
    let popupPresenter: MeetingNotificationPopupPresenter
    let calendarPopupScheduler = MeetingCalendarPopupScheduler()
    private var onOpenMeeting: (DetectedMeeting) -> Void = { _ in }
    private var onStartRecording: (DetectedMeeting) -> Void = { _ in }
    private var onJoinMeeting: (DetectedMeeting) -> Void = { _ in }
    private var onJoinAndStartRecording: (DetectedMeeting) -> Void = { _ in }
    private var pendingResponses: [(actionIdentifier: String, meeting: DetectedMeeting)] = []
    private var callbacksAreConfigured = false
    private var canHandleResponse: () -> Bool = { false }
    private var canStartRecording: () -> Bool = { false }
    private var onRecordingUnavailable: (DetectedMeeting) -> Void = { _ in }
    private var responseAvailabilityObservation: MainActorObservation<Bool>?
    var calendarOperationTask: Task<Void, Never>?
    private var notificationAuthorizationTask: Task<Bool, Never>?
    var activePresentation: MeetingNotificationPresentation?
    var deliveredCalendarIdentifiers = Set<String>()

    package func refreshCategories() {
        registerCategories()
    }

    package func configure(
        canHandleResponse: @escaping () -> Bool,
        canStartRecording: @escaping () -> Bool,
        onRecordingUnavailable: @escaping (DetectedMeeting) -> Void,
        onOpenMeeting: @escaping (DetectedMeeting) -> Void,
        onStartRecording: @escaping (DetectedMeeting) -> Void,
        onJoinMeeting: @escaping (DetectedMeeting) -> Void,
        onJoinAndStartRecording: @escaping (DetectedMeeting) -> Void
    ) {
        self.onOpenMeeting = onOpenMeeting
        self.onStartRecording = onStartRecording
        self.onJoinMeeting = onJoinMeeting
        self.onJoinAndStartRecording = onJoinAndStartRecording
        self.canHandleResponse = canHandleResponse
        self.canStartRecording = canStartRecording
        self.onRecordingUnavailable = onRecordingUnavailable
        callbacksAreConfigured = true
        responseAvailabilityObservation?.cancel()
        responseAvailabilityObservation = MainActorObservation(
            read: { [weak self] in self?.canHandleResponse() ?? false },
            receive: { [weak self] isAvailable in
                if isAvailable { self?.resumePendingResponses() }
            }
        )
        resumePendingResponses()
    }

    private func resumePendingResponses() {
        while callbacksAreConfigured, canHandleResponse(), !pendingResponses.isEmpty {
            let pending = pendingResponses[0]
            let requiresRecording = pending.actionIdentifier == Self.startRecordingActionIdentifier
                || pending.actionIdentifier == Self.joinAndStartRecordingActionIdentifier
            guard !requiresRecording || canStartRecording() else {
                pendingResponses.removeFirst()
                onRecordingUnavailable(pending.meeting)
                continue
            }
            let response = pendingResponses.removeFirst()
            perform(actionIdentifier: response.actionIdentifier, meeting: response.meeting)
        }
    }

    package func requestAuthorizationIfNeeded() async -> Bool {
        if let notificationAuthorizationTask {
            return await notificationAuthorizationTask.value
        }

        let task = Task { @MainActor [notificationCenter] in
            let settings = await notificationCenter.notificationSettings()
            switch settings.authorizationStatus {
            case .authorized, .provisional:
                return true
            case .notDetermined:
                do {
                    return try await notificationCenter.requestAuthorization(options: [.alert, .sound])
                } catch {
                    FeatureErrorReporter.capture(error, context: ["source": "meetingNotificationAuthorization"])
                    return false
                }
            case .denied:
                return false
            @unknown default:
                return false
            }
        }
        notificationAuthorizationTask = task
        let isAuthorized = await task.value
        notificationAuthorizationTask = nil
        return isAuthorized
    }

    package func deliverMicrophoneDetection(_ meeting: DetectedMeeting) async -> Bool {
        let settings = self.settings
        guard settings.meetingDetectionEnabled,
              settings.microphoneMeetingNotificationsEnabled
        else { return false }

        let presentation = settings.meetingNotificationPresentation
        await synchronizePresentation(presentation)
        let title = meeting.calendarEvent == nil ? L10n.meetingDetected : meeting.title
        let body = L10n.meetingDetectedSubtitle(meeting.appName)

        if presentation == .prominentPopup {
            popupPresenter.present(
                MeetingNotificationPopup(
                    id: Self.microphoneRequestPrefix + meeting.id.uuidString,
                    meeting: meeting,
                    title: title,
                    subtitle: meeting.calendarEvent?.calendarName,
                    body: body,
                    isCalendarNotification: false
                ),
                onAction: performPopupAction
            )
            return true
        }

        guard await requestAuthorizationIfNeeded() else { return false }

        do {
            let content = try notificationContent(
                for: meeting,
                title: title,
                body: body,
                categoryIdentifier: Self.microphoneCategoryIdentifier
            )
            let request = UNNotificationRequest(
                identifier: Self.microphoneRequestPrefix + meeting.id.uuidString,
                content: content,
                trigger: nil
            )
            try await notificationCenter.add(request)
            return true
        } catch {
            FeatureErrorReporter.capture(error, context: ["source": "microphoneMeetingNotification"])
            return false
        }
    }

    func registerCategories() {
        let startRecordingAction = UNNotificationAction(
            identifier: Self.startRecordingActionIdentifier,
            title: L10n.startRecording,
            options: [.foreground]
        )
        let joinAndStartRecordingAction = UNNotificationAction(
            identifier: Self.joinAndStartRecordingActionIdentifier,
            title: L10n.joinAndStartRecording,
            options: [.foreground]
        )

        let microphoneCategory = UNNotificationCategory(
            identifier: Self.microphoneCategoryIdentifier,
            actions: [startRecordingAction],
            intentIdentifiers: [],
            options: []
        )
        let calendarCategory = UNNotificationCategory(
            identifier: Self.calendarCategoryIdentifier,
            actions: [startRecordingAction],
            intentIdentifiers: [],
            options: []
        )
        let calendarJoinCategory = UNNotificationCategory(
            identifier: Self.calendarJoinCategoryIdentifier,
            actions: [joinAndStartRecordingAction],
            intentIdentifiers: [],
            options: []
        )

        notificationCenter.setNotificationCategories([
            microphoneCategory,
            calendarCategory,
            calendarJoinCategory,
        ])
    }

    private func notificationContent(
        for meeting: DetectedMeeting,
        title: String,
        subtitle: String? = nil,
        body: String,
        categoryIdentifier: String
    ) throws -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = title
        if let subtitle {
            content.subtitle = subtitle
        }
        content.body = body
        content.categoryIdentifier = categoryIdentifier
        content.sound = .default
        content.threadIdentifier = Self.threadIdentifier
        content.userInfo = try [Self.payloadKey: Self.payload(for: meeting)]
        return content
    }

    func addCalendarNotification(
        for event: CalendarEvent,
        at notificationDate: Date,
        identifier: String
    ) async throws {
        let meeting = DetectedMeeting(
            title: event.resolvedMeetingTitle,
            appName: L10n.calendar,
            bundleIdentifier: event.platform,
            calendarEvent: event
        )
        let categoryIdentifier = event.conferenceURI == nil
            ? Self.calendarCategoryIdentifier
            : Self.calendarJoinCategoryIdentifier
        let content = try notificationContent(
            for: meeting,
            title: meeting.title,
            subtitle: event.calendarName,
            body: L10n.calendarEventStartsInOneMinute,
            categoryIdentifier: categoryIdentifier
        )
        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: max(1, notificationDate.timeIntervalSinceNow),
            repeats: false
        )
        let request = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: trigger
        )
        try await notificationCenter.add(request)
    }

    package func handleResponse(actionIdentifier: String, payload: String?) {
        guard actionIdentifier != UNNotificationDismissActionIdentifier,
              let payload,
              let meeting = Self.meeting(from: payload)
        else { return }

        enqueueResponse(actionIdentifier: actionIdentifier, meeting: meeting)
    }

    private func enqueueResponse(actionIdentifier: String, meeting: DetectedMeeting) {
        pendingResponses.append((actionIdentifier, meeting))
        resumePendingResponses()
    }

    private func perform(actionIdentifier: String, meeting: DetectedMeeting) {
        switch actionIdentifier {
        case UNNotificationDefaultActionIdentifier:
            onOpenMeeting(meeting)
        case Self.startRecordingActionIdentifier:
            onStartRecording(meeting)
        case Self.joinAndStartRecordingActionIdentifier:
            onJoinAndStartRecording(meeting)
        default:
            break
        }
    }

    package func performPopupAction(
        _ popup: MeetingNotificationPopup,
        _ action: MeetingNotificationPopup.Action
    ) {
        action.perform(
            for: popup.meeting,
            onStartRecording: { enqueueResponse(actionIdentifier: Self.startRecordingActionIdentifier, meeting: $0) },
            onJoinMeeting: onJoinMeeting,
            onJoinAndStartRecording: { enqueueResponse(actionIdentifier: Self.joinAndStartRecordingActionIdentifier, meeting: $0) }
        )
    }

    package static func calendarNotificationIdentifier(for event: CalendarEvent) -> String {
        let timestamp = Int(event.startDate.timeIntervalSince1970)
        return "\(calendarRequestPrefix)\(CalendarAutoRecordingEventID(event: event).sortKey).\(timestamp)"
    }

    static func isCalendarNotificationIdentifier(_ identifier: String) -> Bool {
        identifier.hasPrefix(calendarRequestPrefix)
    }

    static func isMicrophoneNotificationIdentifier(_ identifier: String) -> Bool {
        identifier.hasPrefix(microphoneRequestPrefix)
    }

    static func isMeetingNotificationIdentifier(_ identifier: String) -> Bool {
        isCalendarNotificationIdentifier(identifier) || isMicrophoneNotificationIdentifier(identifier)
    }

    private static func payload(for meeting: DetectedMeeting) throws -> String {
        try JSONEncoder().encode(meeting).base64EncodedString()
    }

    static func meeting(from payload: String) -> DetectedMeeting? {
        guard let data = Data(base64Encoded: payload) else { return nil }
        return try? JSONDecoder().decode(DetectedMeeting.self, from: data)
    }
}
