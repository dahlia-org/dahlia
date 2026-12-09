import DahliaDomain
import DahliaFoundation
import Foundation
import Observation
import SwiftUI

/// SwiftUI に公開する、再読込可能で有界な文字起こし projection。
/// 確定文字起こしの正本は SQLite であり、この store は viewport 周辺だけを保持する。
@MainActor
@Observable
package final class TranscriptStore {
    package nonisolated static let initialPageSize = 200
    package nonisolated static let pageSize = 100
    package nonisolated static let maximumConfirmedSegmentCount = 300

    enum UnconfirmedMutation {
        case clear
        case upsert(TranscriptSegment)
    }

    enum FailedPageLoad {
        case earlier
        case later
        case latest
        case earliest
        case visible
    }

    package internal(set) var segments: [TranscriptSegment] = [] {
        didSet { hasConfirmedSegments = segments.contains(where: \.isConfirmed) }
    }

    package var hasConfirmedSegments = false
    package private(set) var recordingSessions: [RecordingSessionTimeline] = []
    package internal(set) var hasEarlierSegments = false
    package internal(set) var hasLaterSegments = false
    package internal(set) var isLoadingInitialPage = false
    package internal(set) var isLoadingPage = false
    package internal(set) var pageLoadError: String?
    package internal(set) var hasNewerSegments = false
    package private(set) var requiresFullMeetingReload = false

    package var recordingStartTime: Date?

    package var timeBase: Date {
        recordingStartTime ?? recordingSessions.first?.startedAt ?? segments.first?.startTime ?? Date()
    }

    /// 表示範囲の持ち主。変わったら描画側は全行を送り直す。
    package var contentID: UUID? { meetingId }

    package var latestConfirmedID: TranscriptSegment.ID? {
        segments.last(where: \.isConfirmed)?.id
    }

    package var confirmedSegmentCount: Int {
        segments.lazy.filter(\.isConfirmed).count
    }

    var meetingId: UUID?
    var pageLoader: TranscriptPageLoader?
    var pagingGeneration = 0
    var projectionRevision = 0
    var isFollowingLatest = true
    var failedPageLoad: FailedPageLoad?
    var pendingLatestReloadWaiters: [CheckedContinuation<Bool, Never>] = []
    var needsVisibleReload = false
    var needsEarliestLoad = false
    var deferredConfirmedSegments: [UUID: TranscriptSegment] = [:]

    // MARK: - Unconfirmed Segment Throttle (per source)

    var unconfirmedThrottleTasks: [String: Task<Void, Never>] = [:]
    var pendingUnconfirmed: [String: UnconfirmedMutation] = [:]
    var lastUnconfirmedUpdate: [String: ContinuousClock.Instant] = [:]
    let throttleInterval: Duration = .milliseconds(200)

    package func prepareForMeetingLoading(meetingId: UUID, loader: TranscriptPageLoader) {
        cancelPendingLatestReloads()
        pagingGeneration &+= 1
        self.meetingId = meetingId
        self.pageLoader = loader
        segments.removeAll()
        hasEarlierSegments = false
        hasLaterSegments = false
        hasNewerSegments = false
        pageLoadError = nil
        requiresFullMeetingReload = false
        failedPageLoad = nil
        isLoadingPage = true
        isLoadingInitialPage = true
        isFollowingLatest = true
        deferredConfirmedSegments.removeAll()
    }

    package func attachPagingContext(meetingId: UUID, loader: TranscriptPageLoader) {
        let meetingChanged = self.meetingId != meetingId
        cancelPendingLatestReloads()
        pagingGeneration &+= 1
        self.meetingId = meetingId
        self.pageLoader = loader
        isLoadingPage = false
        isLoadingInitialPage = false
        if meetingChanged {
            deferredConfirmedSegments.removeAll()
        }
    }

    package func failInitialMeetingLoad(_ error: Error) {
        isLoadingPage = false
        isLoadingInitialPage = false
        pageLoadError = error.localizedDescription
        failedPageLoad = nil
        requiresFullMeetingReload = true
    }

    package func configurePaging(
        meetingId: UUID,
        loader: TranscriptPageLoader,
        initialPage: TranscriptWindow
    ) {
        cancelPendingLatestReloads()
        pagingGeneration &+= 1
        self.meetingId = meetingId
        self.pageLoader = loader
        isFollowingLatest = true
        failedPageLoad = nil
        pageLoadError = nil
        requiresFullMeetingReload = false
        hasNewerSegments = false
        isLoadingPage = false
        isLoadingInitialPage = false
        applyLatestPage(initialPage)
    }

    package func setFollowingLatest(_ followsLatest: Bool) {
        isFollowingLatest = followsLatest
        if followsLatest, !hasLaterSegments {
            hasNewerSegments = false
        }
    }

    @discardableResult
    package func loadEarlier() async -> Bool {
        guard hasEarlierSegments,
              let cursor = confirmedSegments.first.map(TranscriptPageCursor.init(segment:))
        else { return false }
        return await loadPage(.before(cursor), failure: .earlier)
    }

    @discardableResult
    package func loadLater() async -> Bool {
        guard hasLaterSegments,
              let cursor = confirmedSegments.last.map(TranscriptPageCursor.init(segment:))
        else { return false }
        return await loadPage(.after(cursor), failure: .later)
    }

    /// Replace the window with the start of the transcript so the tab can open at its top.
    @discardableResult
    package func loadEarliest() async -> Bool {
        guard hasEarlierSegments else { return false }
        // Live segments arriving from here on stay deferred instead of landing in the window being replaced.
        isFollowingLatest = false
        if isLoadingPage {
            needsEarliestLoad = true
            return false
        }
        return await loadPage(.earliest, failure: .earliest)
    }

    @discardableResult
    package func reloadLatest() async -> Bool {
        await requestLatestReload()
    }

    /// Refresh canonical edits without sending a reader of older pages back to the end.
    @discardableResult
    package func reloadVisible() async -> Bool {
        if isLoadingPage {
            needsVisibleReload = true
            return false
        }
        guard !isFollowingLatest,
              let first = confirmedSegments.first else { return await reloadLatest() }
        return await loadPage(.startingAt(TranscriptPageCursor(segment: first)), failure: .visible)
    }

    @discardableResult
    package func reloadLatestAfterUICompaction() async -> Bool {
        clearAllUnconfirmedSegmentsImmediately()
        return await requestLatestReload()
    }

    @discardableResult
    package func retryPageLoad() async -> Bool {
        switch failedPageLoad {
        case .earlier:
            await loadEarlier()
        case .later:
            await loadLater()
        case .latest:
            await reloadLatest()
        case .earliest:
            await loadEarliest()
        case .visible:
            await reloadVisible()
        case nil:
            false
        }
    }

    package func addSegment(_ segment: TranscriptSegment) {
        projectionRevision &+= 1
        guard segment.isConfirmed else {
            insertInTimeline(segment)
            return
        }

        guard isFollowingLatest, !hasLaterSegments else {
            deferredConfirmedSegments[segment.id] = segment
            trimDeferredConfirmedSegments()
            hasLaterSegments = true
            hasNewerSegments = true
            return
        }

        insertInTimeline(segment)
        let removed = trimConfirmedSegments(keeping: .latest)
        hasEarlierSegments = hasEarlierSegments || removed
    }

    /// previewを同期的に取り除いてから確定セグメントを追加し、SwiftUI上の重複IDを防ぐ。
    package func finalizeSegment(_ segment: TranscriptSegment, forSource sourceLabel: String? = nil) {
        clearUnconfirmedSegmentsImmediately(forSource: sourceLabel)
        addSegment(segment)
    }

    /// 指定ソースの未確定セグメントを更新する。
    /// 200ms 以内の連続呼び出しはスロットルし、最後の状態のみ反映する。
    @discardableResult
    package func updateUnconfirmedSegment(_ segment: TranscriptSegment, forSource sourceLabel: String? = nil) -> TranscriptSegment {
        let mergedSegment = mergedUnconfirmedSegment(segment, forSource: sourceLabel)
        scheduleUnconfirmedMutation(.upsert(mergedSegment), forSource: sourceLabel)
        return mergedSegment
    }

    package func clearUnconfirmedSegments(forSource sourceLabel: String? = nil) {
        scheduleUnconfirmedMutation(.clear, forSource: sourceLabel)
    }

    /// DB 以外の既存呼び出し向け。入力が大きくても projection の上限を超えて保持しない。
    package func loadSegments(_ newSegments: [TranscriptSegment]) {
        projectionRevision &+= 1
        let previews = latestPreviews(in: newSegments)
        let confirmed = newSegments.filter(\.isConfirmed).sorted(by: Self.precedes)
        let boundedConfirmed = confirmed.suffix(Self.maximumConfirmedSegmentCount)
        segments = (Array(boundedConfirmed) + previews).sorted(by: Self.precedes)
        hasEarlierSegments = confirmed.count > boundedConfirmed.count
        hasLaterSegments = false
        hasNewerSegments = false
        isFollowingLatest = true
        deferredConfirmedSegments.removeAll()
    }

    package func loadRecordingSessions(_ sessions: [RecordingSessionTimeline]) {
        recordingSessions = sessions.sorted { lhs, rhs in
            if lhs.offsetSeconds == rhs.offsetSeconds {
                return lhs.startedAt < rhs.startedAt
            }
            return lhs.offsetSeconds < rhs.offsetSeconds
        }
    }

    package func upsertRecordingSession(_ session: RecordingSessionTimeline) {
        if let index = recordingSessions.firstIndex(where: { $0.id == session.id }) {
            recordingSessions[index] = session
        } else {
            recordingSessions.append(session)
        }
        loadRecordingSessions(recordingSessions)
    }

    package func updateTranslatedText(for segmentID: UUID, translatedText: String?) {
        var didUpdate = false
        if var deferred = deferredConfirmedSegments[segmentID] {
            if deferred.translatedText != translatedText {
                deferred.translatedText = translatedText
                deferredConfirmedSegments[segmentID] = deferred
                didUpdate = true
            }
        }
        if let index = segments.firstIndex(where: { $0.id == segmentID }),
           segments[index].translatedText != translatedText {
            segments[index].translatedText = translatedText
            didUpdate = true
        }
        if didUpdate {
            projectionRevision &+= 1
        }
    }

    package func clear() {
        cancelPendingLatestReloads()
        pagingGeneration &+= 1
        projectionRevision &+= 1
        meetingId = nil
        pageLoader = nil
        segments.removeAll()
        recordingSessions.removeAll()
        recordingStartTime = nil
        hasEarlierSegments = false
        hasLaterSegments = false
        isLoadingInitialPage = false
        isLoadingPage = false
        pageLoadError = nil
        requiresFullMeetingReload = false
        hasNewerSegments = false
        failedPageLoad = nil
        isFollowingLatest = true
        deferredConfirmedSegments.removeAll()
        unconfirmedThrottleTasks.values.forEach { $0.cancel() }
        unconfirmedThrottleTasks.removeAll()
        pendingUnconfirmed.removeAll()
        lastUnconfirmedUpdate.removeAll()
    }

    private var confirmedSegments: [TranscriptSegment] {
        segments.filter(\.isConfirmed)
    }

    @discardableResult
    func trimConfirmedSegments(keeping edge: RetainedEdge) -> Bool {
        let confirmed = segments.filter(\.isConfirmed)
        let overflow = confirmed.count - Self.maximumConfirmedSegmentCount
        guard overflow > 0 else { return false }

        let removedIds: Set<UUID> = switch edge {
        case .earliest:
            Set(confirmed.suffix(overflow).map(\.id))
        case .latest:
            Set(confirmed.prefix(overflow).map(\.id))
        }
        segments.removeAll { removedIds.contains($0.id) }
        return true
    }

    func insertInTimeline(_ segment: TranscriptSegment) {
        if let existing = segments.firstIndex(where: { $0.id == segment.id }) {
            // A preview shares its ID with its finalized segment; a late preview must not downgrade it.
            if segment.isConfirmed || !segments[existing].isConfirmed {
                segments[existing] = segment
            }
            return
        }
        let insertionIndex = segments.firstIndex(where: { Self.precedes(segment, $0) }) ?? segments.endIndex
        segments.insert(segment, at: insertionIndex)
    }

    package init() {}
}
