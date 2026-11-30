import Foundation
import GRDB
import Observation

/// Delivers saved speech and screenshot IDs between replies. After persistence stops, the unread draft is frozen before
/// final transcription can replace it. Images and model work stay outside recording finalization.
@MainActor @Observable
final class LiveCanvasCoordinator {
    static let shared = LiveCanvasCoordinator()

    private(set) var meetingID: UUID?
    private(set) var threadID: String?
    private(set) var failedMeetingID: UUID?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored var interval: Duration = .seconds(1)
    @ObservationIgnored private var recording: Recording?
    @ObservationIgnored private var latestRecording: Recording?
    @ObservationIgnored private let queueRun: @Sendable (String, String) async throws -> UUID
    @ObservationIgnored private let runStatus: @Sendable (UUID) async -> String?

    @MainActor
    private final class Recording {
        let initialPositions: Task<(speech: Int64, screenshot: Int64), any Error>
        let fromStart: Bool
        var initialized = false
        var position: Int64 = 0
        var screenshotPosition: Int64 = 0
        var sealing = false
        var frozen: LiveCanvasTranscript.Snapshot?

        init(meetingID: UUID, dbQueue: any DatabaseWriter, fromStart: Bool) {
            self.fromStart = fromStart
            initialPositions = Task { try await dbQueue.read { try LiveCanvasTranscript.lastPositions(meetingID: meetingID, in: $0) } }
        }

        func initialize() async throws {
            let last = try await initialPositions.value
            guard !initialized else { return }
            position = fromStart ? 0 : last.speech
            screenshotPosition = last.screenshot
            initialized = true
        }
    }

    init(
        queueRun: @escaping @Sendable (String, String) async throws -> UUID = { try await PiChatService.shared
            .queueTranscriptRun(threadID: $0, input: $1)
        },
        runStatus: @escaping @Sendable (UUID) async -> String? = { await PiChatService.shared.runStatus($0) }
    ) {
        self.queueRun = queueRun
        self.runStatus = runStatus
    }

    func start(
        meetingID: UUID,
        workspaceID: UUID,
        dbQueue: any DatabaseWriter,
        chatCoordinator: ChatCoordinator,
        fromStart: Bool
    ) {
        guard task == nil else { return }
        let target = ChatMeetingTarget(workspaceID: workspaceID, meetingID: meetingID, dbQueue: dbQueue)
        // Preserve unfinished work in the same way as Create Canvas.
        if let previousID = chatCoordinator.sendInNewDockedChat(L10n.liveCanvasPrompt, meetingTarget: target) {
            MainWindowOpener.shared.openChatWindow(sessionID: previousID)
        }
        let session = chatCoordinator.dockedSession
        startFollowing(meetingID: meetingID, dbQueue: dbQueue, fromStart: fromStart) { session.backendThreadID }
    }

    func startFollowing(meetingID: UUID, dbQueue: any DatabaseWriter, fromStart: Bool, thread: @escaping @MainActor () -> String?) {
        guard task == nil else { return }
        self.meetingID = meetingID
        threadID = nil
        failedMeetingID = nil
        let recording = Recording(meetingID: meetingID, dbQueue: dbQueue, fromStart: fromStart)
        self.recording = recording
        latestRecording = recording
        task = Task { [weak self] in
            await self?.follow(meetingID: meetingID, dbQueue: dbQueue, recording: recording, thread: thread)
        }
    }

    func stop() {
        task?.cancel()
        releaseRecording()
    }

    private func releaseRecording() {
        recording = nil
        task = nil
        meetingID = nil
        threadID = nil
    }

    /// Called after durable persistence and screenshots finish, before final transcription or a new recording can start.
    func recordingDidStop(meetingID: UUID, dbQueue: any DatabaseWriter, saved: Bool = true) async {
        guard self.meetingID == meetingID, let recording, !recording.sealing else { return }
        recording.sealing = true
        do {
            guard saved else { throw CancellationError() }
            try await recording.initialize()
            let position = recording.position
            let screenshotPosition = recording.screenshotPosition
            let frozen = try await dbQueue.read { db in
                try LiveCanvasTranscript.snapshot(meetingID: meetingID, after: position, screenshotAfter: screenshotPosition, in: db)
            }
            guard self.recording === recording else { return }
            recording.frozen = frozen
            recording.sealing = false
            // Its task drains the snapshot independently; the next recording can own the controls immediately.
            releaseRecording()
        } catch {
            if latestRecording === recording { failedMeetingID = meetingID }
            if self.recording === recording { stop() }
        }
    }

    func isFollowing(threadID: String?) -> Bool {
        threadID != nil && self.threadID == threadID
    }

    private func follow(
        meetingID: UUID,
        dbQueue: any DatabaseWriter,
        recording: Recording,
        thread: @MainActor () -> String?
    ) async {
        defer { if self.recording === recording { stop() } }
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
                    guard failures < 2, let retry = try? await queueRun(threadID, run.input) else {
                        if latestRecording === recording { failedMeetingID = meetingID }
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
            guard let batch = await readBatch(meetingID: meetingID, dbQueue: dbQueue, recording: recording) else { continue }
            guard !Task.isCancelled else { return }
            let last = recording.frozen != nil && batch.lines.count < LiveCanvasTranscript.batchLimit
                && batch.screenshots.count < LiveCanvasTranscript.screenshotLimit
            guard !batch.lines.isEmpty || !batch.screenshots.isEmpty || last else { continue }
            let input = LiveCanvasTranscript.message(Array(batch.lines), screenshots: Array(batch.screenshots), meetingID: meetingID, stopped: last)
            guard let run = try? await queueRun(threadID, input) else { continue }
            pending = (run, input, last)
            recording.position = batch.lines.last?.position ?? recording.position
            recording.screenshotPosition = batch.screenshots.last?.position ?? recording.screenshotPosition
        }
    }

    private func readBatch(meetingID: UUID, dbQueue: any DatabaseWriter, recording: Recording) async -> LiveCanvasTranscript.Snapshot? {
        let position = recording.position
        let screenshotPosition = recording.screenshotPosition
        if var frozen = recording.frozen {
            let batch = frozen.batch(after: position, screenshotAfter: screenshotPosition)
            recording.frozen = frozen
            return batch
        }
        let read = try? await dbQueue.read { db in
            try LiveCanvasTranscript.Snapshot(
                lines: ArraySlice(LiveCanvasTranscript.lines(meetingID: meetingID, after: position, in: db)),
                screenshots: ArraySlice(LiveCanvasTranscript.screenshots(meetingID: meetingID, after: screenshotPosition, in: db))
            )
        }
        // A seal that began during this read owns the next input, even if the canonical rows are now replaced.
        guard !recording.sealing, recording.frozen == nil else { return nil }
        return read
    }
}
