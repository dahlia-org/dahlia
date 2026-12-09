import DahliaDomain
import DahliaFoundation
import Foundation
import Observation
import SwiftUI

extension TranscriptStore {
    func requestLatestReload() async -> Bool {
        guard meetingId != nil, pageLoader != nil else { return false }
        if isLoadingPage {
            hasNewerSegments = true
            return await withCheckedContinuation { continuation in
                pendingLatestReloadWaiters.append(continuation)
            }
        }
        return await loadPage(.latest, failure: .latest)
    }

    func loadPage(
        _ direction: TranscriptPageDirection,
        failure: FailedPageLoad
    ) async -> Bool {
        guard !isLoadingPage,
              let meetingId,
              let pageLoader else { return false }

        let generation = pagingGeneration
        let revision = projectionRevision
        isLoadingPage = true
        if case .latest = direction, segments.isEmpty {
            isLoadingInitialPage = true
        }
        pageLoadError = nil
        failedPageLoad = nil
        let didLoad: Bool
        do {
            let limit: Int = switch direction {
            case .latest, .earliest: Self.initialPageSize
            case .startingAt: max(confirmedSegmentCount, Self.pageSize)
            case .before, .after: Self.pageSize
            }
            let page = try await pageLoader.load(
                meetingId: meetingId,
                direction: direction,
                limit: limit
            )
            if generation == pagingGeneration, self.meetingId == meetingId {
                let projectionChangedDuringLoad = revision != projectionRevision

                switch direction {
                case .latest:
                    applyLatestPage(page, preservingExistingProjection: projectionChangedDuringLoad)
                case .before:
                    mergeEarlierPage(page, preservingExistingProjection: projectionChangedDuringLoad)
                case .after:
                    mergeLaterPage(page, preservingExistingProjection: projectionChangedDuringLoad)
                case .startingAt:
                    applyLatestPage(page, preservingExistingProjection: projectionChangedDuringLoad)
                    hasLaterSegments = page.hasLater
                    isFollowingLatest = false
                case .earliest:
                    applyEarliestPage(page)
                }
                didLoad = true
            } else {
                didLoad = false
            }
        } catch is CancellationError {
            didLoad = false
        } catch {
            if generation == pagingGeneration {
                pageLoadError = error.localizedDescription
                failedPageLoad = failure
            }
            didLoad = false
        }

        if generation == pagingGeneration {
            isLoadingPage = false
            isLoadingInitialPage = false
            await performPendingLatestReloadIfNeeded()
            if needsEarliestLoad {
                needsEarliestLoad = false
                await loadEarliest()
            }
            if needsVisibleReload {
                needsVisibleReload = false
                await reloadVisible()
            }
        }
        return didLoad
    }

    func applyLatestPage(
        _ page: TranscriptWindow,
        preservingExistingProjection: Bool = false
    ) {
        var confirmedById = Dictionary(uniqueKeysWithValues: page.segments.map { ($0.id, $0) })
        // The finalized segment can reach SQLite before the UI lane clears its preview.
        let previews = segments.filter { !$0.isConfirmed && confirmedById[$0.id] == nil }
        if preservingExistingProjection {
            for segment in segments where segment.isConfirmed {
                confirmedById[segment.id] = segment
            }
        }
        for segment in deferredConfirmedSegments.values {
            confirmedById[segment.id] = segment
        }
        deferredConfirmedSegments.removeAll()
        segments = (Array(confirmedById.values) + previews).sorted(by: Self.precedes)
        let removed = trimConfirmedSegments(keeping: .latest)
        hasEarlierSegments = page.hasEarlier || removed
        hasLaterSegments = false
        hasNewerSegments = false
        isFollowingLatest = true
    }

    /// Deferred live segments and their newer-content signal survive until a latest reload merges them.
    private func applyEarliestPage(_ page: TranscriptWindow) {
        let pageIDs = Set(page.segments.map(\.id))
        segments = (page.segments + segments.filter { !$0.isConfirmed && !pageIDs.contains($0.id) }).sorted(by: Self.precedes)
        hasEarlierSegments = false
        hasLaterSegments = page.hasLater || !deferredConfirmedSegments.isEmpty
        isFollowingLatest = !hasLaterSegments
    }

    private func mergeEarlierPage(
        _ page: TranscriptWindow,
        preservingExistingProjection: Bool
    ) {
        mergeConfirmedSegments(page.segments, preservingExistingProjection: preservingExistingProjection)
        let removed = trimConfirmedSegments(keeping: .earliest)
        hasEarlierSegments = page.hasEarlier
        hasLaterSegments = hasLaterSegments || page.hasLater || removed
        isFollowingLatest = false
    }

    private func mergeLaterPage(
        _ page: TranscriptWindow,
        preservingExistingProjection: Bool
    ) {
        mergeConfirmedSegments(page.segments, preservingExistingProjection: preservingExistingProjection)
        let removed = trimConfirmedSegments(keeping: .latest)
        hasEarlierSegments = hasEarlierSegments || page.hasEarlier || removed
        hasLaterSegments = page.hasLater
        if !hasLaterSegments {
            hasNewerSegments = false
        }
    }

    private func mergeConfirmedSegments(
        _ incoming: [TranscriptSegment],
        preservingExistingProjection: Bool
    ) {
        var byId = Dictionary(uniqueKeysWithValues: segments.map { ($0.id, $0) })
        for segment in incoming where segment.isConfirmed {
            if !preservingExistingProjection || byId[segment.id]?.isConfirmed != true {
                byId[segment.id] = segment
            }
        }
        segments = byId.values.sorted(by: Self.precedes)
    }

    private func performPendingLatestReloadIfNeeded() async {
        guard !pendingLatestReloadWaiters.isEmpty else { return }
        let waiters = pendingLatestReloadWaiters
        pendingLatestReloadWaiters.removeAll()
        let result = await loadPage(.latest, failure: .latest)
        waiters.forEach { $0.resume(returning: result) }
    }

    func cancelPendingLatestReloads() {
        needsVisibleReload = false
        needsEarliestLoad = false
        let waiters = pendingLatestReloadWaiters
        pendingLatestReloadWaiters.removeAll()
        waiters.forEach { $0.resume(returning: false) }
    }

    func trimDeferredConfirmedSegments() {
        guard deferredConfirmedSegments.count > Self.maximumConfirmedSegmentCount else { return }
        let ordered = deferredConfirmedSegments.values.sorted(by: Self.precedes)
        let retained = ordered.suffix(Self.maximumConfirmedSegmentCount)
        deferredConfirmedSegments = Dictionary(uniqueKeysWithValues: retained.map { ($0.id, $0) })
    }

    enum RetainedEdge {
        case earliest
        case latest
    }

}
