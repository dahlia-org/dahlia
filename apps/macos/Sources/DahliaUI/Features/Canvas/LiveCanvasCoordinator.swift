import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

/// Delivers saved speech and screenshot IDs between replies. After persistence stops, the unread draft is frozen before
/// final transcription can replace it. Images and model work stay outside recording finalization.
@MainActor @Observable
package final class LiveCanvasCoordinator {

    package private(set) var meetingID: UUID?
    package private(set) var threadID: String?
    package private(set) var failedMeetingID: UUID?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored var interval: Duration = .seconds(1)
    @ObservationIgnored private var recording: Recording?
    @ObservationIgnored private var latestRecording: Recording?
    @ObservationIgnored private let openChatWindow: @MainActor (ChatSessionID) -> Void
    @ObservationIgnored private let queueRun: @Sendable (String, String, LiveCanvasTranscript.Delivery) async throws -> UUID
    @ObservationIgnored private let runStatus: @Sendable (UUID) async -> String?
    @ObservationIgnored private let withdrawRuns: @Sendable (LiveCanvasTranscript.Delivery) async -> Void
    @ObservationIgnored private var deliveries: [UUID: Recording] = [:]
    @ObservationIgnored private var liveSessions: [UUID: ChatSessionID] = [:]
    @ObservationIgnored private var liveThreads: [UUID: String] = [:]
    package var hasPendingDeliveries: Bool { !deliveries.isEmpty }

    @MainActor
    private final class Recording {
        package let initialPositions: Task<(speech: Int64, screenshot: Int64), any Error>
        package let fromStart: Bool
        package var initialized = false
        package var position: Int64 = 0
        package var screenshotPosition: Int64 = 0
        package var sealing = false
        package var frozen: LiveCanvasTranscript.Snapshot?
        package let delivery = LiveCanvasTranscript.Delivery()
        package let thread: @MainActor () -> String?
        package var task: Task<Void, Never>?

        package init(meetingID: UUID, dbQueue: any WriteDatabase, fromStart: Bool, thread: @escaping @MainActor () -> String?) {
            self.fromStart = fromStart
            self.thread = thread
            initialPositions = Task { try await LiveCanvasReadStore(database: dbQueue).lastPositions(meetingID: meetingID) }
        }

        package func initialize() async throws {
            let last = try await initialPositions.value
            guard !initialized else { return }
            position = fromStart ? 0 : last.speech
            screenshotPosition = last.screenshot
            initialized = true
        }
    }

    package init(
        service: ChatSessionEngine,
        openChatWindow: @escaping @MainActor (ChatSessionID) -> Void = { _ in },
        queueRun: (@Sendable (String, String, LiveCanvasTranscript.Delivery) async throws -> UUID)? = nil,
        runStatus: (@Sendable (UUID) async -> String?)? = nil,
        withdrawRuns: (@Sendable (LiveCanvasTranscript.Delivery) async -> Void)? = nil
    ) {
        self.openChatWindow = openChatWindow
        self.queueRun = queueRun ?? { try await service
            .queueTranscriptRun(threadID: $0, input: $1, delivery: $2)
        }
        self.runStatus = runStatus ?? { await service.runStatus($0) }
        self.withdrawRuns = withdrawRuns ?? { await service.withdrawTranscriptRuns($0) }
    }

    package func start(
        meetingID: UUID,
        workspaceID: UUID,
        dbQueue: any WriteDatabase,
        chatCoordinator: ChatCoordinator,
        fromStart: Bool
    ) {
        guard task == nil else { return }
        if let sessionID = liveSessions[meetingID], let session = chatCoordinator.session(for: sessionID) {
            trackThread(of: session, meetingID: meetingID)
            if let previousID = chatCoordinator.showLiveSession(sessionID) {
                openChatWindow(previousID)
            }
            if session.backendThreadID == nil, !session.hasPendingGenerationWork {
                let target = ChatMeetingTarget(workspaceID: workspaceID, meetingID: meetingID, dbQueue: dbQueue)
                session.submit(L10n.liveCanvasPrompt, meetingTarget: target)
            }
            startFollowing(meetingID: meetingID, dbQueue: dbQueue, fromStart: fromStart) { session.backendThreadID }
            return
        }
        if let threadID = liveThreads[meetingID] {
            let restored = chatCoordinator.restoreLiveSession(threadID: threadID)
            trackThread(of: restored.session, meetingID: meetingID)
            if let previous = restored.previous { openChatWindow(previous) }
            startFollowing(meetingID: meetingID, dbQueue: dbQueue, fromStart: fromStart) { restored.session.backendThreadID }
            return
        }
        let target = ChatMeetingTarget(workspaceID: workspaceID, meetingID: meetingID, dbQueue: dbQueue)
        // Preserve unfinished work in the same way as Create Canvas.
        if let previousID = chatCoordinator.sendInNewDockedChat(L10n.liveCanvasPrompt, meetingTarget: target) {
            openChatWindow(previousID)
        }
        let session = chatCoordinator.dockedSession
        trackThread(of: session, meetingID: meetingID)
        startFollowing(meetingID: meetingID, dbQueue: dbQueue, fromStart: fromStart) { session.backendThreadID }
    }

    private func trackThread(of session: ChatSessionController, meetingID: UUID) {
        let sessionID = session.id
        liveSessions[meetingID] = sessionID
        session.setBackendThreadDidBindHandler { [weak self] threadID in
            guard let self, liveSessions[meetingID] == sessionID else { return }
            liveThreads[meetingID] = threadID
        }
    }

    package func startFollowing(meetingID: UUID, dbQueue: any WriteDatabase, fromStart: Bool, thread: @escaping @MainActor () -> String?) {
        guard task == nil else { return }
        self.meetingID = meetingID
        threadID = nil
        failedMeetingID = nil
        let previous = deliveries[meetingID]
        if let previous { cancel(previous) }
        // A resumed meeting uses the same scheduler queue; older accepted turns finish before its new batches.
        let destination = previous.flatMap { $0.thread() == nil ? nil : $0.thread } ?? thread
        let recording = Recording(meetingID: meetingID, dbQueue: dbQueue, fromStart: fromStart, thread: destination)
        self.recording = recording
        latestRecording = recording
        task = Task { [weak self] in
            await self?.follow(meetingID: meetingID, dbQueue: dbQueue, recording: recording, thread: recording.thread)
        }
        recording.task = task
        deliveries[meetingID] = recording
    }

    package func stop() {
        if let recording { cancel(recording) }
        releaseRecording()
    }

    private func cancel(_ recording: Recording) {
        recording.delivery.cancel()
        recording.task?.cancel()
        Task { await withdrawRuns(recording.delivery) }
    }

    private func releaseRecording() {
        recording = nil
        task = nil
        meetingID = nil
        threadID = nil
    }

    /// Called after durable persistence and screenshots finish, before final transcription or a new recording can start.
    package func recordingDidStop(meetingID: UUID, dbQueue: any WriteDatabase, saved: Bool = true) async {
        guard self.meetingID == meetingID, let recording, !recording.sealing else { return }
        recording.sealing = true
        do {
            guard saved else { throw CancellationError() }
            try await recording.initialize()
            let position = recording.position
            let screenshotPosition = recording.screenshotPosition
            let frozen = try await LiveCanvasReadStore(database: dbQueue).snapshot(
                meetingID: meetingID, after: position, screenshotAfter: screenshotPosition
            )
            guard self.recording === recording else { return }
            recording.frozen = frozen
            recording.sealing = false
            // Its task drains the snapshot independently; the next recording can own the controls immediately.
            releaseRecording()
        } catch {
            reportFailure(recording, meetingID: meetingID)
            if self.recording === recording { stop() }
        }
    }

    package func isFollowing(threadID: String?) -> Bool {
        threadID != nil && self.threadID == threadID
    }

    private func finish(_ recording: Recording, meetingID: UUID) {
        if deliveries[meetingID] === recording { deliveries[meetingID] = nil }
        recording.task = nil
        if self.recording === recording { releaseRecording() }
    }

    private func reportFailure(_ recording: Recording, meetingID: UUID) {
        if !recording.delivery.isCancelled, latestRecording === recording { failedMeetingID = meetingID }
    }

    private func follow(
        meetingID: UUID,
        dbQueue: any WriteDatabase,
        recording: Recording,
        thread: @MainActor () -> String?
    ) async {
        defer { finish(recording, meetingID: meetingID) }
        guard await (try? recording.initialize()) != nil else { return }
        var destination: String?
        var pending: (run: UUID, input: String, last: Bool)?
        var failures = 0
        while !Task.isCancelled {
            try? await Task.sleep(for: interval)
            guard !Task.isCancelled else { return }
            if recording.sealing { continue }
            guard let threadID = destination ?? thread() else {
                if recording.frozen != nil { return }
                continue
            }
            destination = threadID
            if self.recording === recording { self.threadID = threadID }
            if let run = pending {
                let status = await runStatus(run.run)
                guard !Task.isCancelled else { return }
                switch status {
                case "queued", "running", "waitingForUser": continue
                case "failed":
                    failures += 1
                    guard failures < 2, let retry = try? await queueRun(threadID, run.input, recording.delivery) else {
                        reportFailure(recording, meetingID: meetingID)
                        return
                    }
                    pending = (retry, run.input, run.last)
                    continue
                default:
                    if run.last { return }
                    failures = 0
                }
                pending = nil
            }
            pending = await enqueueNextBatch(meetingID: meetingID, dbQueue: dbQueue, recording: recording, threadID: threadID)
        }
    }

    private func readBatch(meetingID: UUID, dbQueue: any WriteDatabase, recording: Recording) async -> LiveCanvasTranscript.Snapshot? {
        let position = recording.position
        let screenshotPosition = recording.screenshotPosition
        if var frozen = recording.frozen {
            let batch = frozen.batch(after: position, screenshotAfter: screenshotPosition)
            recording.frozen = frozen
            return batch
        }
        let read = try? await LiveCanvasReadStore(database: dbQueue).batch(
            meetingID: meetingID, after: position, screenshotAfter: screenshotPosition
        )
        // A seal that began during this read owns the next input, even if the canonical rows are now replaced.
        guard !recording.sealing, recording.frozen == nil else { return nil }
        return read
    }

    private func isLastBatch(_ batch: LiveCanvasTranscript.Snapshot, recording: Recording) -> Bool {
        recording.frozen != nil && batch.lines.count < LiveCanvasTranscript.batchLimit
            && batch.screenshots.count < LiveCanvasTranscript.screenshotLimit
    }

    private func enqueueNextBatch(
        meetingID: UUID, dbQueue: any WriteDatabase, recording: Recording, threadID: String
    ) async -> (run: UUID, input: String, last: Bool)? {
        guard let batch = await readBatch(meetingID: meetingID, dbQueue: dbQueue, recording: recording) else { return nil }
        guard !Task.isCancelled else { return nil }
        let last = isLastBatch(batch, recording: recording)
        guard !batch.lines.isEmpty || !batch.screenshots.isEmpty || last else { return nil }
        let input = LiveCanvasTranscript.message(Array(batch.lines), screenshots: Array(batch.screenshots), meetingID: meetingID, stopped: last)
        guard let run = try? await queueRun(threadID, input, recording.delivery) else { return nil }
        recording.position = batch.lines.last?.position ?? recording.position
        recording.screenshotPosition = batch.screenshots.last?.position ?? recording.screenshotPosition
        return (run, input, last)
    }

}
