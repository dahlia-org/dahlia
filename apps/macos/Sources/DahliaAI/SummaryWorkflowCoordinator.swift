import DahliaDomain
import DahliaFoundation
import Foundation

/// Serializes summary writes for one Meeting while unrelated Meetings continue independently.
package actor SummaryWorkflowCoordinator {
    private struct Key: Hashable {
        package let database: ObjectIdentifier
        package let meetingID: UUID

        package init(database: ObjectIdentifier, meetingID: UUID) {
            self.database = database
            self.meetingID = meetingID
        }
    }

    private struct Waiter {
        package let ticket: UUID
        package let jobID: UUID
        package let continuation: CheckedContinuation<Void, any Error>

        package init(ticket: UUID, jobID: UUID, continuation: CheckedContinuation<Void, any Error>) {
            self.ticket = ticket
            self.jobID = jobID
            self.continuation = continuation
        }
    }

    private let preferences: PreferencesAccess
    private let engine: SummaryWorkflowEngine
    private(set) var isStopping = false
    private var submitted: [UUID: Task<Void, any Error>] = [:]
    private var active: [Key: UUID] = [:]
    private var waiting: [Key: [Waiter]] = [:]

    package init(
        coreScriptURL: URL?,
        contentProvider: ScreenshotContentProvider = ScreenshotContentProvider(),
        preferences: PreferencesAccess = PreferencesAccess(),
        generate: @escaping SummaryGenerationRunner
    ) {
        self.preferences = preferences
        engine = SummaryWorkflowEngine(coreScriptURL: coreScriptURL, contentProvider: contentProvider, generate: generate)
    }

    /// Retains accepted work independently of a progress subscriber or an open window.
    package func submit(
        request: SummaryWorkflowRequest,
        sessionID: UUID?,
        jobID: UUID,
        onEvent: @escaping @Sendable (SummaryWorkflowEngine.Event) -> Void = { _ in },
        onFinish: @escaping @Sendable () -> Void = {}
    ) throws -> (execution: Task<Void, any Error>, accepted: Bool) {
        guard !isStopping else { throw CancellationError() }
        if let existing = submitted[jobID] { return (existing, false) }
        let execution = Task {
            defer {
                submitted[jobID] = nil
                onFinish()
            }
            do {
                let resolved = try await request.resolvingWorkspaceSettings(preferences: preferences)
                try await execute(request: resolved, sessionID: sessionID, jobID: jobID, onEvent: onEvent)
            } catch {
                if let sessionID, !isStopping {
                    try await RecordingProcessingStore(database: request.dbQueue).update(
                        sessionID: sessionID, expectedJobID: jobID,
                        stage: error is CancellationError ? .cancelled : .failed, error: error.localizedDescription
                    )
                }
                throw error
            }
        }
        submitted[jobID] = execution
        return (execution, true)
    }

    package func cancel(jobID: UUID) {
        submitted[jobID]?.cancel()
    }

    /// Shutdown preserves the persisted stage so the next launch can resume accepted recordings.
    package func stop() async {
        isStopping = true
        let executions = Array(submitted.values)
        for execution in executions {
            execution.cancel()
        }
        for execution in executions {
            _ = await execution.result
        }
    }

    package func execute(
        request: SummaryWorkflowRequest,
        sessionID: UUID?,
        jobID: UUID,
        onEvent: @escaping @Sendable (SummaryWorkflowEngine.Event) -> Void = { _ in }
    ) async throws {
        let key = Key(database: request.dbQueue.identity, meetingID: request.meetingId)
        let ticket = UUID.v7()
        try await acquire(key, ticket: ticket, jobID: jobID)
        defer { release(key, ticket: ticket) }
        try Task.checkCancellation()
        try await engine.execute(request: request, sessionID: sessionID, jobID: jobID, onEvent: onEvent)
    }

    private func acquire(_ key: Key, ticket: UUID, jobID: UUID) async throws {
        guard !isStopping else { throw CancellationError() }
        try Task.checkCancellation()
        if active[key] == nil {
            active[key] = ticket
            return
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiting[key, default: []].append(Waiter(ticket: ticket, jobID: jobID, continuation: continuation))
            }
        } onCancel: {
            Task { await self.cancelWaiting(key, ticket: ticket) }
        }
    }

    private func cancelWaiting(_ key: Key, ticket: UUID) {
        guard let index = waiting[key]?.firstIndex(where: { $0.ticket == ticket }),
              let waiter = waiting[key]?.remove(at: index) else { return }
        if waiting[key]?.isEmpty == true { waiting[key] = nil }
        waiter.continuation.resume(throwing: CancellationError())
    }

    private func release(_ key: Key, ticket: UUID) {
        guard active[key] == ticket else { return }
        guard var queue = waiting[key], !queue.isEmpty else {
            active[key] = nil
            return
        }
        let next = queue.removeFirst()
        waiting[key] = queue.isEmpty ? nil : queue
        active[key] = next.ticket
        next.continuation.resume()
    }

    #if DEBUG
        package var queuedJobIDsForTesting: Set<UUID> { Set(waiting.values.flatMap { $0.map(\.jobID) }) }
    #endif
}
