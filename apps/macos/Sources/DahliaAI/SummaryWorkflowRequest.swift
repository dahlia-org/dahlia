import DahliaDomain
import DahliaFoundation
import Foundation

package struct SummaryWorkflowRequest: Sendable {
    package let meetingId: UUID
    package let meetingName: String
    package let dbQueue: any WriteDatabase
    package let projectURL: URL?
    package let projectName: String
    package let projectDescription: String?
    package let recordingStartedAt: Date
    package let workspaceURL: URL?
    package let recordingSessions: [RecordingSessionTimeline]
    package let options: SummaryGenerationOptions
    package var generationSettings: SummaryGenerationSettings
    package let retriesFailedPersistence: Bool
    package let telemetryTrigger: UsageTelemetryEvent.SummaryTrigger

    package static func persisted(
        meetingId: UUID,
        database: any WriteDatabase,
        workspaceURL: URL?,
        options: SummaryGenerationOptions,
        generationSettings: SummaryGenerationSettings,
        telemetryTrigger: UsageTelemetryEvent.SummaryTrigger,
        snapshot: MeetingReadStore.SummaryContext
    ) throws -> Self {
        guard let meeting = snapshot.meeting else { throw SummaryWorkflowPreparationError.meetingUnavailable }
        let project = snapshot.project
        return Self(
            meetingId: meetingId,
            meetingName: meeting.name.nilIfBlank ?? L10n.newMeeting,
            dbQueue: database,
            projectURL: project.flatMap { project in
                workspaceURL?.appending(path: project.path, directoryHint: .isDirectory)
            },
            projectName: project?.path ?? "",
            projectDescription: project?.description,
            recordingStartedAt: meeting.effectiveRecordingStartedAt,
            workspaceURL: workspaceURL,
            recordingSessions: snapshot.recordingSessions.map(RecordingSessionTimeline.init),
            options: options,
            generationSettings: generationSettings,
            retriesFailedPersistence: false,
            telemetryTrigger: telemetryTrigger
        )
    }

    @concurrent
    package func resolvingWorkspaceSettings(preferences: PreferencesAccess) async throws -> Self {
        var request = self
        let meetingID = request.meetingId
        guard let workspace = try await MeetingReadStore(database: request.dbQueue).workspace(meetingId: meetingID)
        else { throw SummaryWorkflowPreparationError.meetingUnavailable }
        if let capturedID = request.generationSettings.workspaceID {
            guard capturedID == workspace.id else { throw SummaryWorkflowPreparationError.meetingUnavailable }
        } else {
            let options = request.options
            request.generationSettings = preferences.withDefaults { SummaryGenerationSettings.captured(workspace: workspace, defaults: $0) }
                .applying(options: options)
        }
        return request
    }

    package init(
        meetingId: UUID,
        meetingName: String,
        dbQueue: any WriteDatabase,
        projectURL: URL? = nil,
        projectName: String,
        projectDescription: String? = nil,
        recordingStartedAt: Date,
        workspaceURL: URL? = nil,
        recordingSessions: [RecordingSessionTimeline],
        options: SummaryGenerationOptions,
        generationSettings: SummaryGenerationSettings,
        retriesFailedPersistence: Bool,
        telemetryTrigger: UsageTelemetryEvent.SummaryTrigger
    ) {
        self.meetingId = meetingId
        self.meetingName = meetingName
        self.dbQueue = dbQueue
        self.projectURL = projectURL
        self.projectName = projectName
        self.projectDescription = projectDescription
        self.recordingStartedAt = recordingStartedAt
        self.workspaceURL = workspaceURL
        self.recordingSessions = recordingSessions
        self.options = options
        self.generationSettings = generationSettings
        self.retriesFailedPersistence = retriesFailedPersistence
        self.telemetryTrigger = telemetryTrigger
    }
}
