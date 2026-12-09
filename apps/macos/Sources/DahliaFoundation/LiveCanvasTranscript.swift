import Foundation
import Synchronization

/// The confirmed speech and screenshots a chat receives while a meeting records: rows in save order after a position,
/// and the message they make.
package enum LiveCanvasTranscript {
    package static let origin = "transcript"
    package static let batchLimit = 300
    package static let screenshotLimit = 4

    package final class Delivery: Sendable {
        private let cancelled = Mutex(false)
        package init() {}
        package var isCancelled: Bool { cancelled.withLock { $0 } }
        package func cancel() { cancelled.withLock { $0 = true } }
    }

    package struct Line: Equatable, Sendable {
        /// The row's `rowid`, the save order.
        package var position: Int64
        package var text: String
        package init(position: Int64, text: String) { self.position = position
            self.text = text
        }
    }

    package struct Screenshot: Equatable, Sendable {
        package var position: Int64
        package var id: UUID
        package init(position: Int64, id: UUID) { self.position = position
            self.id = id
        }
    }

    package struct Snapshot: Sendable {
        package var lines: ArraySlice<Line>
        package var screenshots: ArraySlice<Screenshot>
        package init(lines: ArraySlice<Line>, screenshots: ArraySlice<Screenshot>) { self.lines = lines
            self.screenshots = screenshots
        }

        package mutating func batch(after position: Int64, screenshotAfter: Int64) -> Self {
            lines = lines.drop(while: { $0.position <= position })
            screenshots = screenshots.drop(while: { $0.position <= screenshotAfter })
            return Self(lines: lines.prefix(batchLimit), screenshots: screenshots.prefix(screenshotLimit))
        }
    }

    /// The run input: the speech in `<transcript>`, one utterance per line, then a `<screenshot>` line for each screenshot
    /// and `<recording state="stopped"/>` once recording has stopped. Images are attached when the run starts.
    package static func message(_ lines: [Line], screenshots: [Screenshot] = [], meetingID: UUID, stopped: Bool) -> String {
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
    package static func notice(_ input: String) -> String {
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

    /// Speech is untrusted: it must not close the block or open a tag of its own.
    package static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\n", with: " ")
    }
}
