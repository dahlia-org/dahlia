import DahliaCalendar
import DahliaFoundation
import Foundation
@preconcurrency import UserNotifications

extension MeetingNotificationService {
    package func replaceCalendarNotifications(with events: [CalendarEvent]) async {
        await enqueueCalendarOperation { [weak self] in
            await self?.performReplaceCalendarNotifications(with: events)
        }
    }

    package func cancelCalendarNotifications() async {
        await enqueueCalendarOperation { [weak self] in
            await self?.removeCalendarNotifications(includeDelivered: true)
        }
    }

    private func performReplaceCalendarNotifications(with events: [CalendarEvent]) async {
        let settings = self.settings
        let presentation = settings.meetingNotificationPresentation
        await synchronizePresentation(presentation)
        guard settings.meetingDetectionEnabled else {
            calendarPopupScheduler.cancel()
            popupPresenter.removeAll()
            await removeSystemMeetingNotifications()
            return
        }
        if !settings.microphoneMeetingNotificationsEnabled {
            popupPresenter.removeMicrophoneNotifications()
            await removeSystemMicrophoneNotifications()
        }
        guard settings.calendarEventMeetingNotificationsEnabled else {
            await removeCalendarNotifications(includeDelivered: true)
            return
        }

        let now = Date.now
        let schedule = calendarSchedule(for: events, filter: settings.calendarEventFilter, now: now)
        if presentation == .prominentPopup {
            await removeSystemCalendarNotifications(includeDelivered: true)
            replaceCalendarPopupNotifications(with: schedule)
            return
        }

        await replaceSystemCalendarNotifications(with: schedule)
    }

    private func removeCalendarNotifications(includeDelivered: Bool) async {
        calendarPopupScheduler.cancel()
        popupPresenter.removeCalendarNotifications()
        await removeSystemCalendarNotifications(includeDelivered: includeDelivered)
    }

    private func removeSystemCalendarNotifications(includeDelivered: Bool) async {
        let pendingRequests = await notificationCenter.pendingNotificationRequests()
        guard !Task.isCancelled else { return }
        let pendingIdentifiers = pendingRequests
            .map(\.identifier)
            .filter(Self.isCalendarNotificationIdentifier)
        if !pendingIdentifiers.isEmpty {
            notificationCenter.removePendingNotificationRequests(withIdentifiers: pendingIdentifiers)
        }

        guard includeDelivered else { return }
        let deliveredNotifications = await notificationCenter.deliveredNotifications()
        guard !Task.isCancelled else { return }
        let deliveredIdentifiers = deliveredNotifications
            .map(\.request.identifier)
            .filter(Self.isCalendarNotificationIdentifier)
        if !deliveredIdentifiers.isEmpty {
            notificationCenter.removeDeliveredNotifications(withIdentifiers: deliveredIdentifiers)
        }
    }

    private func removeSystemMeetingNotifications() async {
        let pendingRequests = await notificationCenter.pendingNotificationRequests()
        let pendingIdentifiers = pendingRequests
            .map(\.identifier)
            .filter(Self.isMeetingNotificationIdentifier)
        if !pendingIdentifiers.isEmpty {
            notificationCenter.removePendingNotificationRequests(withIdentifiers: pendingIdentifiers)
        }

        let deliveredNotifications = await notificationCenter.deliveredNotifications()
        let deliveredIdentifiers = deliveredNotifications
            .map(\.request.identifier)
            .filter(Self.isMeetingNotificationIdentifier)
        deliveredCalendarIdentifiers.formUnion(
            deliveredIdentifiers.filter(Self.isCalendarNotificationIdentifier)
        )
        if !deliveredIdentifiers.isEmpty {
            notificationCenter.removeDeliveredNotifications(withIdentifiers: deliveredIdentifiers)
        }
    }

    private func removeSystemMicrophoneNotifications() async {
        let pendingRequests = await notificationCenter.pendingNotificationRequests()
        let pendingIdentifiers = pendingRequests
            .map(\.identifier)
            .filter(Self.isMicrophoneNotificationIdentifier)
        if !pendingIdentifiers.isEmpty {
            notificationCenter.removePendingNotificationRequests(withIdentifiers: pendingIdentifiers)
        }

        let deliveredNotifications = await notificationCenter.deliveredNotifications()
        let deliveredIdentifiers = deliveredNotifications
            .map(\.request.identifier)
            .filter(Self.isMicrophoneNotificationIdentifier)
        if !deliveredIdentifiers.isEmpty {
            notificationCenter.removeDeliveredNotifications(withIdentifiers: deliveredIdentifiers)
        }
    }

    private func enqueueCalendarOperation(
        _ operation: @escaping @MainActor () async -> Void
    ) async {
        let previousTask = calendarOperationTask
        previousTask?.cancel()

        let nextTask = Task { @MainActor in
            await previousTask?.value
            guard !Task.isCancelled else { return }
            await operation()
        }
        calendarOperationTask = nextTask
        await nextTask.value
    }

    private func calendarSchedule(
        for events: [CalendarEvent],
        filter: CalendarEventFilter,
        now: Date
    ) -> [(event: CalendarEvent, notificationDate: Date)] {
        CalendarMeetingNotificationPlanner.schedule(
            for: events,
            filter: filter,
            now: now,
            limit: Self.maximumScheduledCalendarNotifications
        )
    }

    private func replaceCalendarPopupNotifications(
        with schedule: [(event: CalendarEvent, notificationDate: Date)]
    ) {
        let scheduledIdentifiers = Set(schedule.map { Self.calendarNotificationIdentifier(for: $0.event) })
        popupPresenter.retainCalendarNotifications(withIdentifiers: scheduledIdentifiers)
        calendarPopupScheduler.replace(
            with: schedule,
            identifierForEvent: Self.calendarNotificationIdentifier,
            onPresent: { [weak self] event, identifier in
                self?.presentCalendarPopup(for: event, identifier: identifier)
            }
        )
    }

    private func presentCalendarPopup(for event: CalendarEvent, identifier: String) {
        guard deliveredCalendarIdentifiers.insert(identifier).inserted else { return }
        let meeting = DetectedMeeting(
            title: event.resolvedMeetingTitle,
            appName: L10n.calendar,
            bundleIdentifier: event.platform,
            calendarEvent: event
        )
        popupPresenter.present(
            MeetingNotificationPopup(
                id: identifier,
                meeting: meeting,
                title: meeting.title,
                subtitle: event.calendarName,
                body: L10n.calendarEventStartsInOneMinute,
                isCalendarNotification: true
            ),
            onAction: performPopupAction
        )
    }

    func synchronizePresentation(_ presentation: MeetingNotificationPresentation) async {
        guard activePresentation != presentation else { return }
        activePresentation = presentation
        calendarPopupScheduler.cancel()
        popupPresenter.removeAll()
        if presentation == .prominentPopup {
            await removeSystemMeetingNotifications()
        }
    }

    private func replaceSystemCalendarNotifications(with schedule: [(event: CalendarEvent, notificationDate: Date)]) async {
        calendarPopupScheduler.cancel()
        popupPresenter.removeCalendarNotifications()
        let isAuthorized = await requestAuthorizationIfNeeded()
        guard !Task.isCancelled else { return }
        guard isAuthorized else {
            await removeCalendarNotifications(includeDelivered: false)
            return
        }

        let scheduledIdentifiers = Set(
            schedule.map { Self.calendarNotificationIdentifier(for: $0.event) }
        )

        let pendingRequests = await notificationCenter.pendingNotificationRequests()
        guard !Task.isCancelled else { return }
        let pendingIdentifiers = pendingRequests
            .map(\.identifier)
            .filter(Self.isCalendarNotificationIdentifier)
        if !pendingIdentifiers.isEmpty {
            notificationCenter.removePendingNotificationRequests(withIdentifiers: pendingIdentifiers)
        }

        let deliveredNotifications = await notificationCenter.deliveredNotifications()
        guard !Task.isCancelled else { return }
        let deliveredIdentifiers = Set(
            deliveredNotifications
                .map(\.request.identifier)
                .filter(Self.isCalendarNotificationIdentifier)
        )
        deliveredCalendarIdentifiers.formUnion(deliveredIdentifiers)
        let staleDeliveredIdentifiers = CalendarMeetingNotificationPlanner.staleDeliveredIdentifiers(
            from: deliveredIdentifiers,
            scheduledIdentifiers: scheduledIdentifiers
        )
        notificationCenter.removeDeliveredNotifications(withIdentifiers: staleDeliveredIdentifiers)

        registerCategories()

        for (event, notificationDate) in schedule {
            guard !Task.isCancelled else { return }
            let identifier = Self.calendarNotificationIdentifier(for: event)
            guard !deliveredCalendarIdentifiers.contains(identifier) else { continue }

            do {
                try await addCalendarNotification(
                    for: event,
                    at: notificationDate,
                    identifier: identifier
                )
            } catch {
                FeatureErrorReporter.capture(
                    error,
                    context: [
                        "source": "calendarMeetingNotification",
                        "platform": event.platform,
                        "platformId": event.platformId,
                    ]
                )
            }
        }
    }

}
