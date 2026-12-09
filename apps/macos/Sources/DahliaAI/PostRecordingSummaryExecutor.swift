import DahliaDomain
import DahliaFoundation
import Foundation

/// Runs a persisted summary even when no window or feature store is alive.
package struct PostRecordingSummaryExecutor: PostRecordingSummaryTrigger {
    package let database: any WriteDatabase
    package let workflow: SummaryWorkflowCoordinator
    private let observe: @Sendable (SummaryWorkflowRequest, UUID, Task<Void, any Error>, AsyncStream<SummaryWorkflowEngine.Event>) -> Void

    package init(
        database: any WriteDatabase,
        workflow: SummaryWorkflowCoordinator,
        observe: @escaping @Sendable (SummaryWorkflowRequest, UUID, Task<Void, any Error>, AsyncStream<SummaryWorkflowEngine.Event>)
            -> Void = { _, _, _, _ in }
    ) {
        self.database = database
        self.workflow = workflow
        self.observe = observe
    }

    package func triggerSummary(_ request: PostRecordingSummaryRequest) async throws {
        let summaryRequest = try await makeRequest(request)
        let (events, continuation) = AsyncStream.makeStream(of: SummaryWorkflowEngine.Event.self, bufferingPolicy: .bufferingNewest(8))
        let submission = try await workflow.submit(
            request: summaryRequest, sessionID: request.sessionID, jobID: request.jobID,
            onEvent: { continuation.yield($0) }, onFinish: { continuation.finish() }
        )
        guard submission.accepted else { return }
        let execution = submission.execution
        observe(summaryRequest, request.jobID, execution, events)

    }

    private func makeRequest(_ request: PostRecordingSummaryRequest) async throws -> SummaryWorkflowRequest {
        let context = try await MeetingReadStore(database: database).fetchSummaryContext(meetingID: request.meetingID)
        return try SummaryWorkflowRequest.persisted(
            meetingId: request.meetingID, database: database, workspaceURL: request.workspaceURL,
            options: request.options, generationSettings: request.generationSettings,
            telemetryTrigger: .automaticAfterBatch, snapshot: context
        )
    }
}
