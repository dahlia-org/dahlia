import AppKit
import DahliaCalendar
import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow
import Foundation
import Observation

/// 入力プロセスに基づく会議候補の通知と録音停止、およびカレンダー自動録音を管理する。
@MainActor
@Observable

package final class MeetingDetectionService {
    package var isRecording: () -> Bool = { false }
    package var isActivelyRecording: () -> Bool = { false }
    package var onAutomaticRecording: (CalendarEvent) -> Void = { _ in }
    package var onAutomaticRecordingStop: () -> Void = {}

    var windowDetectedBrowserContexts = Set<MeetingAudioContext>()
    var meetingAudioSnapshot: MeetingAudioActivityMonitor.Snapshot?
    var recordingActivityTracker = MeetingRecordingActivityTracker()
    private var notificationSettingsSignature: String?
    @ObservationIgnored private var settingsObservation: MainActorObservation<UInt64>?
    @ObservationIgnored private var calendarObservation: MainActorObservation<CalendarInputs>?
    @ObservationIgnored private var readinessObservation: MainActorObservation<UInt64>?
    @ObservationIgnored private var settingsChangeTask: Task<Void, Never>?
    @ObservationIgnored private var calendarChangeTask: Task<Void, Never>?
    let settings: AppSettings
    private var windowScanTimer: Timer?
    private var windowScanTask: Task<Void, Never>?
    private var windowScanTaskID: UUID?
    var calendarPowerObservers: [NSObjectProtocol] = []
    var calendarRefreshTask: Task<Void, Never>?
    var calendarSourceRefreshTask: Task<Void, Never>?
    var calendarSourceRefreshTaskID: UUID?
    var calendarSourceRefreshGeneration: UInt64 = 0
    var calendarSchedulingTask: Task<Void, Never>?
    var calendarAutoRecordingTask: Task<Void, Never>?
    var isCalendarSchedulingSuspendedForSleep = false
    private var notificationAuthorizationTask: Task<Void, Never>?
    var meetingAudioMonitorCommandTask: Task<Void, Never>?
    var meetingAudioMonitorCommandID: UUID?
    var recordingActivityEvaluationTask: Task<Void, Never>?
    var meetingAudioMonitoringGeneration: UInt64 = 0
    var isStarted = false
    var isRecordingLifecycleActive = false
    var isMeetingAudioMonitoringRunning = false
    let notificationService: MeetingNotificationService
    let calendarAutoRecordingStore: CalendarAutoRecordingStore
    let calendarSourceCoordinator: CalendarSourceCoordinator
    let meetingAudioActivityMonitor: MeetingAudioActivityMonitor
    private let meetingWindowDetectionWorker: MeetingWindowDetectionWorker
    let now: () -> Date

    package init(
        settings: AppSettings = AppSettings(),
        notificationService: MeetingNotificationService,
        calendarAutoRecordingStore: CalendarAutoRecordingStore,
        calendarSourceCoordinator: CalendarSourceCoordinator,
        meetingAudioActivityMonitor: MeetingAudioActivityMonitor = MeetingAudioActivityMonitor(),
        meetingWindowDetectionWorker: MeetingWindowDetectionWorker = MeetingWindowDetectionWorker(),
        now: @escaping () -> Date = { .now }
    ) {
        self.settings = settings
        self.notificationService = notificationService
        self.calendarAutoRecordingStore = calendarAutoRecordingStore
        self.calendarSourceCoordinator = calendarSourceCoordinator
        self.meetingAudioActivityMonitor = meetingAudioActivityMonitor
        self.meetingWindowDetectionWorker = meetingWindowDetectionWorker
        self.now = now
    }

    package func start() {
        guard !isStarted else {
            reconcileSettings()
            return
        }

        isStarted = true
        observeSettings()
        observeCalendarEvents()
        observeCalendarPowerEvents()
        startCalendarRefreshLoop()
        reconcileSettings()
    }

    package func stop() async {
        guard isStarted else { return }
        isStarted = false
        isRecordingLifecycleActive = false
        settingsObservation?.cancel()
        settingsObservation = nil
        calendarObservation?.cancel()
        calendarObservation = nil
        readinessObservation?.cancel()
        readinessObservation = nil
        settingsChangeTask?.cancel()
        settingsChangeTask = nil
        calendarChangeTask?.cancel()
        calendarChangeTask = nil
        stopWindowTitleScanning()
        stopMeetingAudioMonitoring()
        calendarRefreshTask?.cancel()
        calendarRefreshTask = nil
        calendarSourceRefreshGeneration &+= 1
        calendarSourceRefreshTask?.cancel()
        calendarSourceRefreshTask = nil
        calendarSourceRefreshTaskID = nil
        calendarSchedulingTask?.cancel()
        calendarSchedulingTask = nil
        calendarAutoRecordingTask?.cancel()
        calendarAutoRecordingTask = nil
        isCalendarSchedulingSuspendedForSleep = false
        let notificationCenter = NSWorkspace.shared.notificationCenter
        for observer in calendarPowerObservers {
            notificationCenter.removeObserver(observer)
        }
        calendarPowerObservers.removeAll()
        notificationAuthorizationTask?.cancel()
        notificationAuthorizationTask = nil
        notificationSettingsSignature = nil

        await meetingAudioMonitorCommandTask?.value
        await notificationService.cancelCalendarNotifications()
    }

    private func observeSettings() {
        let preferences = settings.preferences
        settingsObservation = MainActorObservation(read: { preferences.observationRevision }, receive: { [weak self] _ in
            guard let self else { return }
            settingsChangeTask?.cancel()
            settingsChangeTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                self?.reconcileSettings()
            }
        })
    }

    private struct CalendarInputs {
        package var events: [CalendarSource: [CalendarEvent]]
        package var selections: [CalendarAutoRecordingSelection]

        package init(events: [CalendarSource: [CalendarEvent]], selections: [CalendarAutoRecordingSelection]) {
            self.events = events
            self.selections = selections
        }
    }

    private func observeCalendarEvents() {
        let coordinator = calendarSourceCoordinator
        let reservations = calendarAutoRecordingStore
        calendarObservation = MainActorObservation(read: {
            CalendarInputs(events: coordinator.eventsBySource, selections: reservations.selections)
        }, receive: { [weak self] _ in
            guard let self else { return }
            calendarChangeTask?.cancel()
            calendarChangeTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                self?.calendarInputsDidChange()
            }
        })
        readinessObservation = MainActorObservation(read: { coordinator.readinessRevision }, receive: { [weak self] _ in
            self?.rescheduleAutomaticRecording()
        })
    }

    private func reconcileSettings() {
        guard isStarted else { return }
        let settings = settings
        reconcileMeetingAudioMonitoring()
        let settingsSignature = [
            settings.meetingDetectionEnabled.description,
            settings.microphoneMeetingNotificationsEnabled.description,
            settings.automaticMeetingEndRecordingStopEnabled.description,
            settings.calendarEventMeetingNotificationsEnabled.description,
            settings.meetingNotificationPresentationRawValue,
            settings.enabledCalendarSources.map(\.rawValue).sorted().joined(separator: ","),
            settings.includesAllDayCalendarEvents.description,
            settings.includesCalendarEventsWithoutOtherAttendees.description,
            settings.includesCalendarEventsWithoutConferenceURI.description,
            settings.includesUnconfirmedCalendarEvents.description,
            settings.includesDeclinedCalendarEvents.description,
            settings.includesOutOfOfficeCalendarEvents.description,
            settings.appLanguageRawValue,
        ].joined(separator: "|")
        guard notificationSettingsSignature != settingsSignature else { return }
        notificationSettingsSignature = settingsSignature

        notificationService.refreshCategories()
        notificationAuthorizationTask?.cancel()
        if settings.meetingDetectionEnabled,
           settings.microphoneMeetingNotificationsEnabled,
           !settings.calendarEventMeetingNotificationsEnabled,
           settings.meetingNotificationPresentation == .systemNotification {
            notificationAuthorizationTask = Task {
                _ = await notificationService.requestAuthorizationIfNeeded()
            }
        }

        if shouldRefreshCalendarSources {
            requestCalendarSourceRefresh(force: false)
        } else {
            cancelCalendarSourceRefresh()
        }

        rescheduleCalendarNotifications()
        rescheduleAutomaticRecording()
    }

    func startWindowTitleScanning() {
        guard windowScanTimer == nil else { return }
        windowScanTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.scanWindowTitles()
            }
        }
        scanWindowTitles()
    }

    func stopWindowTitleScanning() {
        windowScanTimer?.invalidate()
        windowScanTimer = nil
        windowScanTask?.cancel()
        windowScanTask = nil
        windowScanTaskID = nil
        windowDetectedBrowserContexts.removeAll()
    }

    private func scanWindowTitles() {
        guard windowScanTask == nil else { return }
        let taskID = UUID.v7()
        windowScanTaskID = taskID
        windowScanTask = Task { [weak self, meetingWindowDetectionWorker] in
            let detection = await meetingWindowDetectionWorker.detect()
            guard let self, windowScanTaskID == taskID else { return }
            windowScanTask = nil
            windowScanTaskID = nil
            guard !Task.isCancelled,
                  settings.automaticMeetingEndRecordingStopEnabled,
                  isRecordingLifecycleActive,
                  isActivelyRecording() else { return }
            applyWindowDetection(detection, observedAt: ContinuousClock.now)
        }
    }

    private func applyWindowDetection(
        _ detection: MeetingWindowDetection?,
        observedAt: ContinuousClock.Instant
    ) {
        windowDetectedBrowserContexts = detection?.browserContexts ?? []
        updateBrowserCorroboration(at: observedAt)
    }

    // MARK: - 会議音声プロセスによる開始通知と録音停止

    func deliverStartNotification(for context: MeetingAudioContext) {
        let settings = settings
        guard settings.meetingDetectionEnabled,
              settings.microphoneMeetingNotificationsEnabled,
              !isRecording()
        else { return }

        let calendarEvent = recentCalendarEvent()
        let application = context.notificationApplication
        let meeting = DetectedMeeting(
            title: calendarEvent?.resolvedMeetingTitle ?? L10n.newMeeting,
            appName: application.name,
            bundleIdentifier: application.bundleIdentifier,
            calendarEvent: calendarEvent
        )

        Task { [notificationService] in
            await notificationService.deliverMicrophoneDetection(meeting)
        }
    }

    package func recordingDidStart() {
        isRecordingLifecycleActive = true
        armRecordingActivity(at: ContinuousClock.now)
        reconcileMeetingAudioMonitoring()
    }

    package func recordingDidStop() {
        isRecordingLifecycleActive = false
        resetRecordingActivityTracking()
        reconcileMeetingAudioMonitoring()
    }

    private func recentCalendarEvent() -> CalendarEvent? {
        let currentDate = now()
        let windowStart = currentDate.addingTimeInterval(-300)

        return selectedUpcomingEvents
            .filter { event in
                !event.isAllDay
                    && event.startDate >= windowStart
                    && event.startDate <= currentDate
                    && event.endDate >= currentDate
            }
            .min { lhs, rhs in
                if lhs.startDate != rhs.startDate {
                    return lhs.startDate > rhs.startDate
                }
                if lhs.endDate != rhs.endDate {
                    return lhs.endDate < rhs.endDate
                }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
    }

    var selectedUpcomingEvents: [CalendarEvent] {
        calendarSourceCoordinator.events(for: settings.enabledCalendarSources)
    }

    var automaticRecordingEvents: [CalendarEvent] {
        calendarSourceCoordinator.events(
            for: settings.enabledCalendarSources,
            requiringLoadedSources: true
        )
    }
}
