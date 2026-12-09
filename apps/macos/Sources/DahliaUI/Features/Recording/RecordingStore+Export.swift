import AppKit
import CoreAudio
import CoreMedia
import DahliaAI
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow
import Observation
import Speech
import SwiftUI
import UniformTypeIdentifiers

package extension RecordingStore {
    /// 要約なしで文字起こしの書き出しのみ実行する。メインアクター外で実行。
    func exportFiles(
        workspaceURL: URL,
        meetingId: UUID,
        projectName: String,
        createdAt: Date,
        segments: [TranscriptSegment],
        recordingSessions: [RecordingSessionTimeline]
    ) async {
        do {
            _ = try await TranscriptExportService.exportTranscriptInBackground(
                workspaceURL: workspaceURL, meetingId: meetingId, projectName: projectName,
                createdAt: createdAt, segments: segments, recordingSessions: recordingSessions
            )
        } catch {
            setErrorMessage(error.localizedDescription, meetingId: meetingId)
        }
    }

    // MARK: - Note Auto-Save

    func exportTranscript() {
        guard let meetingId = currentMeetingId,
              let dbQueue = currentDbQueue else { return }
        let recordingSessions = store.recordingSessions
        let timeBase = store.timeBase

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "transcript_\(Self.fileDateFormatter.string(from: store.recordingStartTime ?? Date())).txt"

        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                guard let self else { return }
                self.usageTelemetryReporter(.export(.started, destination: .localFiles, trigger: .manual))
                guard await self.retryFailedPersistenceIfNeeded() else {
                    self.usageTelemetryReporter(.export(.failed(.export), destination: .localFiles, trigger: .manual))
                    return
                }
                do {
                    try await TextContentAccess.withContent(meetingId: meetingId, entities: [.transcript], dbQueue: dbQueue) {
                        try await FullTranscriptLoader.writePlainText(
                            meetingId: meetingId, dbQueue: dbQueue, recordingSessions: recordingSessions, timeBase: timeBase, to: url
                        )
                    }
                    self.usageTelemetryReporter(.export(.completed, destination: .localFiles, trigger: .manual))
                } catch {
                    self.setErrorMessage(error.localizedDescription, meetingId: meetingId)
                    self.usageTelemetryReporter(.export(.failed(.export), destination: .localFiles, trigger: .manual))
                }
            }
        }
    }

}
