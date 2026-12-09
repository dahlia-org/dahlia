import DahliaFoundation
import Foundation

/// 現在の録音セッションに限った、一時的なライブ字幕の表示状態。
@MainActor
package final class LiveCaptionStore {
    package enum OverlayChange {
        case reload
        case preview(TranscriptSegment)
        case finalized(TranscriptSegment)
        case clearPreview(sourceLabel: String?)
        case update(TranscriptSegment)
    }

    package private(set) var segments: [TranscriptSegment] = []
    package private(set) var activeSessionId: UUID?
    package private(set) var failureMessage: String?
    private var overlayObservers: [UUID: @MainActor (OverlayChange) -> Void] = [:]

    /// Registers before returning; preview/finalized ordering stays synchronous on MainActor.
    package func observeOverlay(_ receive: @escaping @MainActor (OverlayChange) -> Void) -> OverlayObservation {
        let id = UUID()
        overlayObservers[id] = receive
        return OverlayObservation { [weak self] in self?.overlayObservers[id] = nil }
    }

    @MainActor
    package final class OverlayObservation {
        private let cancel: @MainActor () -> Void
        fileprivate init(cancel: @escaping @MainActor () -> Void) { self.cancel = cancel }
        isolated deinit { cancel() }
    }

    private func publishOverlay(_ change: OverlayChange) {
        for receive in Array(overlayObservers.values) {
            receive(change)
        }
    }

    private var segmentIndices: [UUID: Int] = [:]

    /// 新しいセッションを開始する。同じセッションへの再設定は現在の字幕を維持する。
    package func start(sessionId: UUID) {
        guard activeSessionId != sessionId else { return }

        segments.removeAll()
        segmentIndices.removeAll()
        failureMessage = nil
        activeSessionId = sessionId
        publishOverlay(.reload)
    }

    package func apply(event: TranscriptionEvent) {
        switch event {
        case let .preview(segment):
            guard accepts(segment) else { return }
            upsertPreview(segment)
        case let .finalized(segment):
            guard accepts(segment) else { return }
            appendFinalized(segment)
        case let .clearPreview(sessionId, sourceLabel):
            guard activeSessionId == sessionId else { return }
            clearPreview(forSource: sourceLabel)
        case let .previewTranslation(sessionId, segmentID, translatedText),
             let .translation(sessionId, segmentID, translatedText):
            guard activeSessionId == sessionId,
                  let index = segmentIndices[segmentID] else { return }
            segments[index].translatedText = translatedText
            publishOverlay(.update(segments[index]))
        case let .failure(sessionId, _, _, message):
            guard activeSessionId == sessionId else { return }
            failureMessage = message
        }
    }

    /// 正本文字起こしの現在セッション分を、字幕を有効化した時点の初期値として取り込む。
    package func seed(_ newSegments: [TranscriptSegment], sessionId: UUID) {
        guard activeSessionId == sessionId else { return }
        let incomingSegments = newSegments.filter { $0.sessionId == sessionId }
        guard !segments.isEmpty else {
            segments = incomingSegments
            rebuildSegmentIndices()
            publishOverlay(.reload)
            return
        }

        var mergedSegments = segments.filter(\.isConfirmed)
        var confirmedIndices = Dictionary(uniqueKeysWithValues: mergedSegments.enumerated().map { ($1.id, $0) })
        for segment in incomingSegments where segment.isConfirmed {
            if let index = confirmedIndices[segment.id] {
                mergedSegments[index] = segment
            } else {
                confirmedIndices[segment.id] = mergedSegments.endIndex
                mergedSegments.append(segment)
            }
        }
        mergedSegments.append(contentsOf: incomingSegments.filter { !$0.isConfirmed })
        segments = mergedSegments
        rebuildSegmentIndices()
        publishOverlay(.reload)
    }

    package func clear() {
        segments.removeAll()
        segmentIndices.removeAll()
        activeSessionId = nil
        failureMessage = nil
        publishOverlay(.reload)
    }

    private func accepts(_ segment: TranscriptSegment) -> Bool {
        guard let activeSessionId else { return false }
        return segment.sessionId == activeSessionId
    }

    private func upsertPreview(_ newSegment: TranscriptSegment) {
        var preview = newSegment
        preview.isConfirmed = false

        if let existingPreviewIndex = previewIndex(forSource: preview.audioSource) {
            let existingPreview = segments[existingPreviewIndex]
            if preview.translatedText == nil, existingPreview.id == preview.id {
                preview.translatedText = existingPreview.translatedText
            }
            var replacement = Array(segments[segments.index(after: existingPreviewIndex)...])
            replacement.append(preview)
            replaceSegments(from: existingPreviewIndex, with: replacement)
        } else {
            segmentIndices[preview.id] = segments.endIndex
            segments.append(preview)
        }
        publishOverlay(.preview(preview))
    }

    private func appendFinalized(_ newSegment: TranscriptSegment) {
        var finalized = newSegment
        finalized.isConfirmed = true

        let existingSegmentIndex = segmentIndices[finalized.id]
        if let existingSegmentIndex, finalized.translatedText == nil {
            finalized.translatedText = segments[existingSegmentIndex].translatedText
        }

        let confirmedInsertionIndex = segments.lastIndex(where: \.isConfirmed).map { $0 + 1 } ?? segments.startIndex
        let replacementStart = min(existingSegmentIndex ?? confirmedInsertionIndex, confirmedInsertionIndex)
        var replacement = Array(segments[replacementStart...])
        replacement.removeAll {
            $0.id == finalized.id || (!$0.isConfirmed && $0.audioSource == finalized.audioSource)
        }
        let insertionIndex = replacement.lastIndex(where: \.isConfirmed).map { $0 + 1 } ?? replacement.startIndex
        replacement.insert(finalized, at: insertionIndex)
        replaceSegments(from: replacementStart, with: replacement)
        publishOverlay(.finalized(finalized))
    }

    private func clearPreview(forSource sourceLabel: String?) {
        guard let index = previewIndex(forSource: sourceLabel) else { return }
        segmentIndices.removeValue(forKey: segments[index].id)
        segments.remove(at: index)
        refreshSegmentIndices(from: index)
        publishOverlay(.clearPreview(sourceLabel: sourceLabel))
    }

    private func previewIndex(forSource sourceLabel: String?) -> Int? {
        let previewStartIndex = segments.lastIndex(where: \.isConfirmed).map { $0 + 1 } ?? segments.startIndex
        return segments[previewStartIndex...].lastIndex {
            !$0.isConfirmed && $0.audioSource == sourceLabel
        }
    }

    private func replaceSegments(from startIndex: Int, with replacement: [TranscriptSegment]) {
        for segment in segments[startIndex...] {
            segmentIndices.removeValue(forKey: segment.id)
        }
        segments.replaceSubrange(startIndex..., with: replacement)
        refreshSegmentIndices(from: startIndex)
    }

    private func rebuildSegmentIndices() {
        segmentIndices = Dictionary(uniqueKeysWithValues: segments.enumerated().map { ($1.id, $0) })
    }

    private func refreshSegmentIndices(from startIndex: Int) {
        for index in startIndex ..< segments.endIndex {
            segmentIndices[segments[index].id] = index
        }
    }

    package init() {}
}
