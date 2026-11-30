import DahliaRuntimeSupport
import Foundation
import GRDB
import Synchronization

/// The confirmed speech and screenshots a chat receives while a meeting records: rows in save order after a position,
/// and the message they make.
enum LiveCanvasTranscript {
    static let origin = "transcript"
    static let batchLimit = 300
    static let screenshotLimit = 4

    final class Delivery: Sendable {
        private let cancelled = Mutex(false)
        var isCancelled: Bool { cancelled.withLock { $0 } }
        func cancel() { cancelled.withLock { $0 = true } }
    }

    struct Line: Equatable, Sendable {
        /// The row's `rowid`, the save order.
        var position: Int64
        var text: String
    }

    struct Screenshot: Equatable, Sendable {
        var position: Int64
        var id: UUID
    }

    struct Snapshot: Sendable {
        var lines: ArraySlice<Line>
        var screenshots: ArraySlice<Screenshot>

        mutating func batch(after position: Int64, screenshotAfter: Int64) -> Self {
            lines = lines.drop(while: { $0.position <= position })
            screenshots = screenshots.drop(while: { $0.position <= screenshotAfter })
            return Self(lines: lines.prefix(batchLimit), screenshots: screenshots.prefix(screenshotLimit))
        }
    }

    static func snapshot(meetingID: UUID, after position: Int64, screenshotAfter: Int64, in db: Database) throws -> Snapshot {
        try Snapshot(
            lines: ArraySlice(lines(meetingID: meetingID, after: position, limit: Int.max, in: db)),
            screenshots: ArraySlice(screenshots(meetingID: meetingID, after: screenshotAfter, limit: Int.max, in: db))
        )
    }

    /// Speech of the meeting saved after `position`, in save order.
    static func lines(meetingID: UUID, after position: Int64, limit: Int = batchLimit, in db: Database) throws -> [Line] {
        try Row.fetchAll(db, sql: """
        SELECT t.rowid AS position, b.text FROM transcript_segments t JOIN transcript_segment_bodies b ON b.segmentId = t.id
        WHERE t.meetingId = ? AND t.rowid > ? ORDER BY t.rowid LIMIT ?
        """, arguments: [meetingID, position, limit]).map { Line(position: $0["position"], text: $0["text"]) }
    }

    /// Screenshots of the meeting saved after `position`, in save order.
    static func screenshots(
        meetingID: UUID, after position: Int64, limit: Int = screenshotLimit, in db: Database
    ) throws -> [Screenshot] {
        // `meeting_images` is a view; its rows are the meeting's screenshot attachments.
        try Row.fetchAll(db, sql: """
        SELECT a.rowid AS position, a.id FROM meeting_attachments a JOIN files f ON f.id = a.fileId
        WHERE a.meetingId = ? AND a.rowid > ? AND json_extract(f.metadata, '$.source') = 'screenshot' ORDER BY a.rowid LIMIT ?
        """, arguments: [meetingID, position, limit]).map { Screenshot(position: $0["position"], id: $0["id"]) }
    }

    static func lastPositions(meetingID: UUID, in db: Database) throws -> (speech: Int64, screenshot: Int64) {
        let speech = try Int64.fetchOne(db, sql: "SELECT MAX(rowid) FROM transcript_segments WHERE meetingId = ?", arguments: [meetingID])
        let screenshot = try Int64.fetchOne(db, sql: "SELECT MAX(rowid) FROM meeting_attachments WHERE meetingId = ?", arguments: [meetingID])
        return (speech ?? 0, screenshot ?? 0)
    }

    /// The run input: the speech in `<transcript>`, one utterance per line, then a `<screenshot>` line for each screenshot
    /// and `<recording state="stopped"/>` once recording has stopped. Images are attached when the run starts.
    static func message(_ lines: [Line], screenshots: [Screenshot] = [], meetingID: UUID, stopped: Bool) -> String {
        let id = TypeID.encode(meetingID, as: .meeting)
        var parts: [String] = []
        if !lines.isEmpty {
            parts.append("<transcript meeting_id=\"\(id)\">\n\(lines.map { escaped($0.text) }.joined(separator: "\n"))\n</transcript>")
        }
        parts += screenshots.map { "<screenshot id=\"\(TypeID.encode($0.id, as: .attachment))\"/>" }
        if stopped { parts.append("<recording meeting_id=\"\(id)\" state=\"stopped\"/>") }
        return parts.joined(separator: "\n")
    }

    /// The one line the chat shows for a run in place of the speech.
    static func notice(_ input: String) -> String {
        // Speech is escaped onto one line each, so only Dahlia's own lines start with `<`.
        let lines = input.split(separator: "\n", omittingEmptySubsequences: false)
        let speech = lines.firstIndex { $0.hasPrefix("<transcript ") }.flatMap { open in
            lines[open...].firstIndex(of: "</transcript>").map { $0 - open - 1 }
        } ?? 0
        let screenshots = lines.count { $0.hasPrefix("<screenshot ") }
        let stopped = lines.contains { $0.hasPrefix("<recording ") }
        return [
            speech > 0 ? L10n.liveCanvasReceivedSpeech(speech) : nil,
            screenshots > 0 ? L10n.liveCanvasReceivedScreenshots(screenshots) : nil,
            stopped ? L10n.liveCanvasRecordingStopped : nil,
        ].compactMap(\.self).joined(separator: " ")
    }

    /// The input with each `<screenshot>` line's image attached, resized for AI input.
    /// One that cannot be read is left out.
    static func attachingScreenshots(_ inputs: [AgentInput]) async -> [AgentInput] {
        var result = inputs
        let ids = inputs.compactMap(\.textValue).flatMap { $0.split(separator: "\n") }.compactMap { line -> String? in
            guard line.hasPrefix("<screenshot id=\""), line.hasSuffix("\"/>") else { return nil }
            return String(line.dropFirst("<screenshot id=\"".count).dropLast("\"/>".count))
        }
        for id in ids {
            guard let uuid = try? TypeID.decode(id, as: .attachment),
                  let content = try? await ScreenshotContentProvider.shared.content(id: uuid),
                  let image = CGImageDecoder.decode(content.data, maxPixelSize: ImageEncoder.aiInputMaximumLongEdge),
                  let encoded = ImageEncoder.encode(image) else { continue }
            let mimeType = ImageEncoder.mimeType(for: encoded) ?? "image/webp"
            result += [.imageMetadata("<screenshot id=\"\(id)\"/>"), .imageDataURI("data:\(mimeType);base64,\(encoded.base64EncodedString())")]
        }
        return result
    }

    /// Speech is untrusted: it must not close the block or open a tag of its own.
    static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\n", with: " ")
    }
}

extension PiChatService {
    /// Queues one run that hands a chat the new speech and screenshots of the meeting it follows. It waits behind a
    /// turn already in the thread and runs under Auto review, or the thread's stricter choice, at low effort for speed.
    func queueTranscriptRun(threadID: String, input: String, delivery: LiveCanvasTranscript.Delivery = .init()) throws -> UUID {
        guard !delivery.isCancelled else { throw CancellationError() }
        let thread = try history().thread(id: threadID, accountID: AppAccount.key)
        let id = UUID.v7()
        var run = ChatRunRecord(
            id: id, threadID: threadID, rootRunID: id, status: "queued", input: input, model: thread.model,
            effort: "low", approvalMethod: ChatApprovalMethod.autoReview.rawValue, createdAt: .now
        )
        run.origin = LiveCanvasTranscript.origin
        try history().dbQueue.write { try run.insert($0) }
        transcriptDeliveries[id] = delivery
        Task { await scheduleRuns(accountID: AppAccount.key) }
        return id
    }

    func runStatus(_ id: UUID) -> String? {
        guard let run = try? history().run(id: id) else { return nil }
        return run.stoppedByUser ? "interrupted" : run.status
    }

    func withdrawTranscriptRuns(_ delivery: LiveCanvasTranscript.Delivery) {
        delivery.cancel()
        for (id, source) in transcriptDeliveries where source === delivery {
            if (try? history().run(id: id)?.status) == "queued" {
                try? history().interruptQueuedRun(id)
                transcriptDeliveries[id] = nil
            }
        }
        publishStates()
    }
}
