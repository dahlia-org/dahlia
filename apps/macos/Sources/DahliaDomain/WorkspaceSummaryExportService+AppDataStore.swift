import DahliaFoundation
import Foundation

package extension WorkspaceSummaryExportService {
    static func exportSupportingArtifacts(
        workspaceURL: URL,
        meetingId: UUID,
        projectName: String,
        createdAt: Date,
        segments: [TranscriptSegment],
        recordingSessions: [RecordingSessionTimeline],
        screenshots: [MeetingScreenshotRecord],
        contentProvider: ScreenshotContentProvider = ScreenshotContentProvider(),
        dbQueue: AppDataStore?
    ) async throws {
        try await exportSupportingArtifacts(
            workspaceURL: workspaceURL,
            meetingId: meetingId,
            projectName: projectName,
            createdAt: createdAt,
            segments: segments,
            recordingSessions: recordingSessions,
            screenshots: screenshots,
            contentProvider: contentProvider,
            dbQueue: dbQueue?.writer
        )
    }

    static func exportSupportingArtifacts(
        workspaceURL: URL,
        meetingId: UUID,
        projectName: String,
        createdAt: Date,
        segments: [TranscriptSegment],
        recordingSessions: [RecordingSessionTimeline],
        screenshots: [MeetingScreenshotRecord],
        contentProvider: ScreenshotContentProvider = ScreenshotContentProvider(),
        dbQueue: AppDataStore?,
        exportTranscript: @escaping TranscriptExporter
    ) async throws {
        try await exportSupportingArtifacts(
            workspaceURL: workspaceURL,
            meetingId: meetingId,
            projectName: projectName,
            createdAt: createdAt,
            segments: segments,
            recordingSessions: recordingSessions,
            screenshots: screenshots,
            contentProvider: contentProvider,
            dbQueue: dbQueue?.writer,
            exportTranscript: exportTranscript
        )
    }
}
