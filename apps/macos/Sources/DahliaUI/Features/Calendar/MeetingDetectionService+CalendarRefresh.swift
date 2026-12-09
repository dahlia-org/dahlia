import AppKit
import DahliaCalendar
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

extension MeetingDetectionService {
    func startCalendarRefreshLoop() {
        calendarRefreshTask?.cancel()
        calendarRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                requestCalendarSourceRefresh(force: false, coalescesWithActiveRefresh: true)

                do {
                    try await Task.sleep(for: .seconds(60))
                } catch {
                    return
                }
            }
        }
    }

    func requestCalendarSourceRefresh(
        force: Bool,
        resumesAfterWake: Bool = false,
        coalescesWithActiveRefresh: Bool = false
    ) {
        guard isStarted,
              !isCalendarSchedulingSuspendedForSleep || resumesAfterWake else { return }
        if coalescesWithActiveRefresh, calendarSourceRefreshTask != nil {
            return
        }

        calendarSourceRefreshGeneration &+= 1
        let generation = calendarSourceRefreshGeneration
        let taskID = UUID()
        let previousTask = calendarSourceRefreshTask
        previousTask?.cancel()

        let task = Task { [weak self] in
            if let previousTask {
                await previousTask.value
            }
            guard let self else { return }
            defer { finishCalendarSourceRefresh(taskID: taskID) }
            guard !Task.isCancelled,
                  isStarted,
                  generation == calendarSourceRefreshGeneration else { return }

            let refreshedEvents = await refreshEnabledCalendarSources(force: force)
            guard !Task.isCancelled,
                  isStarted,
                  generation == calendarSourceRefreshGeneration else { return }

            finishCalendarSourceRefresh(taskID: taskID)
            if resumesAfterWake {
                isCalendarSchedulingSuspendedForSleep = false
            }
            rescheduleAutomaticRecording(events: refreshedEvents)
        }
        calendarSourceRefreshTaskID = taskID
        calendarSourceRefreshTask = task
    }

    func cancelCalendarSourceRefresh() {
        calendarSourceRefreshGeneration &+= 1
        calendarSourceRefreshTask?.cancel()
    }

    private func finishCalendarSourceRefresh(taskID: UUID) {
        guard calendarSourceRefreshTaskID == taskID else { return }
        calendarSourceRefreshTask = nil
        calendarSourceRefreshTaskID = nil
    }

    private func refreshEnabledCalendarSources(force: Bool = false) async -> [CalendarEvent] {
        let settings = settings
        guard shouldRefreshCalendarSources else { return [] }
        calendarAutoRecordingTask?.cancel()
        calendarAutoRecordingTask = nil

        await calendarSourceCoordinator.refreshEnabledSources(settings.enabledCalendarSources, force: force)
        return calendarSourceCoordinator.events(
            for: settings.enabledCalendarSources,
            requiringLoadedSources: true
        )
    }

    func observeCalendarPowerEvents() {
        let notificationCenter = NSWorkspace.shared.notificationCenter
        let sleepObserver = notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.prepareCalendarSchedulingForSleep()
            }
        }
        let wakeObserver = notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshCalendarAfterWake()
            }
        }
        calendarPowerObservers = [sleepObserver, wakeObserver]
    }

    private func prepareCalendarSchedulingForSleep() {
        isCalendarSchedulingSuspendedForSleep = true
        calendarAutoRecordingTask?.cancel()
        calendarAutoRecordingTask = nil
        cancelCalendarSourceRefresh()
    }

    private func refreshCalendarAfterWake() {
        requestCalendarSourceRefresh(force: true, resumesAfterWake: true)
    }

    func rescheduleCalendarNotifications() {
        calendarSchedulingTask?.cancel()
        let events = selectedUpcomingEvents
        calendarSchedulingTask = Task { [notificationService] in
            await notificationService.replaceCalendarNotifications(with: events)
        }
    }

    var shouldRefreshCalendarSources: Bool {
        let settings = settings
        return (settings.meetingDetectionEnabled && settings.calendarEventMeetingNotificationsEnabled)
            || calendarAutoRecordingStore.hasSelections
    }

    func calendarInputsDidChange() {
        rescheduleCalendarNotifications()
        rescheduleAutomaticRecording()
    }

    func rescheduleAutomaticRecording(events providedEvents: [CalendarEvent]? = nil) {
        guard !isCalendarSchedulingSuspendedForSleep,
              calendarSourceRefreshTask == nil else { return }
        calendarAutoRecordingTask?.cancel()
        calendarAutoRecordingTask = nil

        let currentDate = now()
        let events = providedEvents ?? automaticRecordingEvents
        calendarAutoRecordingStore.synchronize(with: events, now: currentDate)
        let selections = calendarAutoRecordingStore.selections
        let dueEvents = CalendarAutoRecordingPlanner.dueEvents(
            events: events,
            selections: selections,
            now: currentDate
        )

        if let event = dueEvents.first {
            let dueEventIDs = Set(dueEvents.map(CalendarAutoRecordingEventID.init(event:)))
            calendarAutoRecordingStore.consume(dueEventIDs)
            guard !isRecording() else { return }
            onAutomaticRecording(event)
            return
        }

        guard let evaluationDate = CalendarAutoRecordingPlanner.nextEvaluationDate(
            events: events,
            selections: selections,
            now: currentDate
        ) else { return }

        let delay = evaluationDate.timeIntervalSince(currentDate)
        calendarAutoRecordingTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.rescheduleAutomaticRecording()
        }
    }

    // MARK: - ブラウザ会議ウィンドウ

}
