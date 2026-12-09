import DahliaDomain
import DahliaFoundation
import Foundation
import Observation
import SwiftUI

extension TranscriptStore {
    static func precedes(_ lhs: TranscriptSegment, _ rhs: TranscriptSegment) -> Bool {
        if lhs.startTime == rhs.startTime {
            return lhs.id.uuidString < rhs.id.uuidString
        }
        return lhs.startTime < rhs.startTime
    }

    func latestPreviews(in source: [TranscriptSegment]) -> [TranscriptSegment] {
        var previews: [String: TranscriptSegment] = [:]
        for segment in source where !segment.isConfirmed {
            previews[segment.audioSource ?? ""] = segment
        }
        return Array(previews.values)
    }

    func clearUnconfirmedSegmentsImmediately(forSource sourceLabel: String?) {
        projectionRevision &+= 1
        let key = sourceLabel ?? ""
        unconfirmedThrottleTasks[key]?.cancel()
        unconfirmedThrottleTasks[key] = nil
        pendingUnconfirmed[key] = nil
        segments.removeAll { !$0.isConfirmed && $0.audioSource == sourceLabel }
        lastUnconfirmedUpdate[key] = .now
    }

    func clearAllUnconfirmedSegmentsImmediately() {
        projectionRevision &+= 1
        unconfirmedThrottleTasks.values.forEach { $0.cancel() }
        unconfirmedThrottleTasks.removeAll()
        pendingUnconfirmed.removeAll()
        lastUnconfirmedUpdate.removeAll()
        segments.removeAll { !$0.isConfirmed }
    }

    func scheduleUnconfirmedMutation(_ mutation: UnconfirmedMutation, forSource sourceLabel: String? = nil) {
        let key = sourceLabel ?? ""
        let now = ContinuousClock.now
        pendingUnconfirmed[key] = mutation

        let lastUpdate = lastUnconfirmedUpdate[key] ?? now - throttleInterval
        guard now - lastUpdate >= throttleInterval else {
            if unconfirmedThrottleTasks[key] == nil {
                unconfirmedThrottleTasks[key] = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(200))
                    guard let self, let pending = self.pendingUnconfirmed[key] else { return }
                    self.applyUnconfirmedMutation(pending, forSource: sourceLabel)
                    self.unconfirmedThrottleTasks[key] = nil
                }
            }
            return
        }

        applyUnconfirmedMutation(mutation, forSource: sourceLabel)
    }

    private func applyUnconfirmedMutation(_ mutation: UnconfirmedMutation, forSource sourceLabel: String? = nil) {
        projectionRevision &+= 1
        let existingIndex = segments.lastIndex(where: { !$0.isConfirmed && $0.audioSource == sourceLabel })

        switch mutation {
        case .clear:
            if let index = existingIndex {
                segments.remove(at: index)
            }
        case let .upsert(segment):
            if let index = existingIndex {
                segments[index] = segment
            } else {
                insertInTimeline(segment)
            }
        }

        let key = sourceLabel ?? ""
        lastUnconfirmedUpdate[key] = .now
        pendingUnconfirmed[key] = nil
    }

    func mergedUnconfirmedSegment(_ segment: TranscriptSegment, forSource sourceLabel: String?) -> TranscriptSegment {
        let existingSegment = existingUnconfirmedSegment(forSource: sourceLabel)
        return TranscriptSegment(
            id: existingSegment?.id ?? segment.id,
            sessionId: segment.sessionId ?? existingSegment?.sessionId,
            startTime: segment.startTime,
            endTime: segment.endTime,
            text: segment.text,
            translatedText: segment.translatedText ?? existingSegment?.translatedText,
            isConfirmed: false,
            audioSource: segment.audioSource,
            speakerLabel: segment.speakerLabel
        )
    }

    private func existingUnconfirmedSegment(forSource sourceLabel: String?) -> TranscriptSegment? {
        let key = sourceLabel ?? ""
        if let pendingMutation = pendingUnconfirmed[key] {
            switch pendingMutation {
            case .clear:
                return nil
            case let .upsert(segment):
                return segment
            }
        }

        return segments.last(where: { !$0.isConfirmed && $0.audioSource == sourceLabel })
    }

}
