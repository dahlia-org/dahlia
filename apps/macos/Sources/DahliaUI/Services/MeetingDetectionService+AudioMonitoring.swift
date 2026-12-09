import AppKit
import DahliaCalendar
import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow
import Foundation
import Observation

extension MeetingDetectionService {
    func reconcileMeetingAudioMonitoring() {
        let settings = settings
        let shouldNotifyMeetingStart = settings.meetingDetectionEnabled
            && settings.microphoneMeetingNotificationsEnabled
        let policy = MeetingAudioMonitoringPolicy(
            startNotificationsEnabled: shouldNotifyMeetingStart,
            automaticStopEnabled: settings.automaticMeetingEndRecordingStopEnabled,
            isRecording: isRecordingLifecycleActive
        )

        if policy.shouldMonitorProcesses {
            startMeetingAudioMonitoring()
        } else {
            stopMeetingAudioMonitoring()
        }

        if policy.shouldScanBrowserWindows {
            armRecordingActivityIfNeeded()
            startWindowTitleScanning()
        } else {
            resetRecordingActivityTracking()
            stopWindowTitleScanning()
        }
    }

    private func startMeetingAudioMonitoring() {
        guard !isMeetingAudioMonitoringRunning else { return }
        isMeetingAudioMonitoringRunning = true
        meetingAudioMonitoringGeneration &+= 1
        let generation = meetingAudioMonitoringGeneration
        enqueueMeetingAudioMonitorCommand { [weak self, meetingAudioActivityMonitor] in
            await meetingAudioActivityMonitor.start(
                onChange: { [weak self] snapshot in
                    self?.handleMeetingAudioSnapshot(snapshot, generation: generation)
                },
                onQueryFailure: { [weak self] in
                    self?.handleMeetingAudioQueryFailure(generation: generation)
                }
            )
        }
    }

    func stopMeetingAudioMonitoring() {
        guard isMeetingAudioMonitoringRunning else { return }
        isMeetingAudioMonitoringRunning = false
        meetingAudioMonitoringGeneration &+= 1
        meetingAudioSnapshot = nil
        resetRecordingActivityTracking()
        enqueueMeetingAudioMonitorCommand { [meetingAudioActivityMonitor] in
            await meetingAudioActivityMonitor.stop()
        }
    }

    private func enqueueMeetingAudioMonitorCommand(
        _ operation: @escaping @MainActor () async -> Void
    ) {
        let previousTask = meetingAudioMonitorCommandTask
        let commandID = UUID.v7()
        meetingAudioMonitorCommandID = commandID
        meetingAudioMonitorCommandTask = Task { [weak self] in
            await previousTask?.value
            await operation()
            guard self?.meetingAudioMonitorCommandID == commandID else { return }
            self?.meetingAudioMonitorCommandTask = nil
            self?.meetingAudioMonitorCommandID = nil
        }
    }

    private func handleMeetingAudioSnapshot(
        _ snapshot: MeetingAudioActivityMonitor.Snapshot,
        generation: UInt64
    ) {
        guard isMeetingAudioMonitoringRunning,
              generation == meetingAudioMonitoringGeneration else { return }
        meetingAudioSnapshot = snapshot
        let recordingIsActive = isRecordingLifecycleActive && isActivelyRecording()

        if let context = MeetingStartNotificationPlanner.context(
            for: snapshot,
            isRecording: isRecording()
        ) {
            deliverStartNotification(for: context)
        }

        if settings.automaticMeetingEndRecordingStopEnabled, recordingIsActive {
            armRecordingActivityIfNeeded(at: snapshot.observedAt)
            let shouldStop = recordingActivityTracker.shouldStop(after: snapshot)
            updateRecordingActivityEvaluationTask()
            if shouldStop {
                onAutomaticRecordingStop()
            }
        } else if isRecordingLifecycleActive, !recordingIsActive {
            isRecordingLifecycleActive = false
            resetRecordingActivityTracking()
            reconcileMeetingAudioMonitoring()
        }
    }

    private func handleMeetingAudioQueryFailure(generation: UInt64) {
        guard isMeetingAudioMonitoringRunning,
              generation == meetingAudioMonitoringGeneration else { return }
        meetingAudioSnapshot = nil
        cancelRecordingActivityEvaluation()
        recordingActivityTracker.audioObservationFailed()
        guard isRecordingLifecycleActive, !isActivelyRecording() else { return }
        isRecordingLifecycleActive = false
        resetRecordingActivityTracking()
        reconcileMeetingAudioMonitoring()
    }

    private func armRecordingActivityIfNeeded(at instant: ContinuousClock.Instant = ContinuousClock.now) {
        guard !recordingActivityTracker.isArmed else { return }
        armRecordingActivity(at: instant)
    }

    func armRecordingActivity(at instant: ContinuousClock.Instant) {
        cancelRecordingActivityEvaluation()
        recordingActivityTracker.recordingDidStart(
            at: instant,
            currentSnapshot: meetingAudioSnapshot
        )
    }

    private func updateRecordingActivityEvaluationTask() {
        cancelRecordingActivityEvaluation()
        guard let deadline = recordingActivityTracker.nextEvaluationDeadline else { return }

        recordingActivityEvaluationTask = Task { @MainActor [weak self] in
            do {
                try await ContinuousClock().sleep(until: deadline)
            } catch {
                return
            }
            guard let self,
                  isRecordingLifecycleActive,
                  isActivelyRecording() else { return }
            recordingActivityEvaluationTask = nil
            if recordingActivityTracker.shouldStop(at: ContinuousClock.now) {
                onAutomaticRecordingStop()
            }
        }
    }

    private func cancelRecordingActivityEvaluation() {
        recordingActivityEvaluationTask?.cancel()
        recordingActivityEvaluationTask = nil
    }

    func resetRecordingActivityTracking() {
        cancelRecordingActivityEvaluation()
        recordingActivityTracker.reset()
    }

    func updateBrowserCorroboration(at instant: ContinuousClock.Instant) {
        guard settings.automaticMeetingEndRecordingStopEnabled,
              isRecordingLifecycleActive,
              isActivelyRecording() else { return }
        let previousEvaluationDeadline = recordingActivityTracker.nextEvaluationDeadline
        recordingActivityTracker.observeBrowserCorroboration(
            browserContexts: windowDetectedBrowserContexts,
            observedAudioContexts: meetingAudioSnapshot?.observedContexts ?? [],
            at: instant
        )
        if recordingActivityTracker.nextEvaluationDeadline != previousEvaluationDeadline {
            updateRecordingActivityEvaluationTask()
        }
    }

}
