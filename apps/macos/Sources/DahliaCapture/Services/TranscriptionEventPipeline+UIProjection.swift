import DahliaFoundation
import Foundation
import os

extension TranscriptionEventPipeline {
    func enqueueUIEvent(_ event: TranscriptionEvent) {
        switch event {
        case let .preview(segment):
            let key = PreviewKey(sessionId: segment.sessionId, sourceLabel: segment.audioSource)
            compactUIProjectionIfNeeded()
            latestPreviews[key] = event
            guard previewSequences[key] == nil else { return }
            pendingUIEventCount += 1
            let sequence = appendUIItem(.preview(key))
            previewSequences[key] = sequence

        case let .finalized(segment):
            discardPendingPreview(sessionId: segment.sessionId, sourceLabel: segment.audioSource)
            if segment.isConfirmed {
                appendReloadableUIItem(.reloadableEvent(event))
            } else {
                appendControlUIEvent(event)
            }

        case let .clearPreview(sessionId, sourceLabel):
            discardPendingPreview(sessionId: sessionId, sourceLabel: sourceLabel)
            appendControlUIEvent(event)

        case .translation:
            appendReloadableUIItem(.reloadableEvent(event))

        case .previewTranslation, .failure:
            appendControlUIEvent(event)
        }
    }

    private func appendControlUIEvent(_ event: TranscriptionEvent) {
        compactUIProjectionIfNeeded()
        let key = uiControlKey(for: event)
        latestControls[key] = event
        guard controlSequences[key] == nil else { return }
        pendingUIEventCount += 1
        controlSequences[key] = appendUIItem(.control(key))
    }

    @discardableResult
    private func appendReloadableUIItem(_ item: UIItem) -> UInt64 {
        compactUIProjectionIfNeeded()
        pendingUIEventCount += 1
        return appendUIItem(item)
    }

    private func compactUIProjectionIfNeeded() {
        if pendingUIEventCount >= Self.maximumPendingUIEventCount {
            compactUIProjectionForReload()
        }
    }

    @discardableResult
    func appendUIItem(_ item: UIItem) -> UInt64 {
        let sequence = nextUISequence
        uiItems[sequence] = item
        nextUISequence &+= 1
        return sequence
    }

    private func compactUIProjectionForReload() {
        let retainedControlSequences = retainedUIControlSequences()
        var compactedItems: [UIItem] = []
        var insertedReload = false
        for sequence in uiDequeueSequence ..< nextUISequence {
            guard let item = compactedUIItem(
                at: sequence,
                retainingControlsAt: retainedControlSequences
            ) else { continue }
            if case .reloadRequired = item {
                guard !insertedReload else { continue }
                insertedReload = true
            }
            compactedItems.append(item)
        }

        latestPreviews.removeAll()
        previewSequences.removeAll()
        let retainedControlKeys = Set(compactedItems.compactMap { item -> UIControlKey? in
            if case let .control(key) = item { return key }
            return nil
        })
        latestControls = latestControls.filter { retainedControlKeys.contains($0.key) }
        controlSequences.removeAll(keepingCapacity: true)
        uiItems.removeAll(keepingCapacity: true)
        uiDequeueSequence = 0
        nextUISequence = 0
        for item in compactedItems {
            let sequence = appendUIItem(item)
            if case let .control(key) = item {
                controlSequences[key] = sequence
            }
        }
        pendingUIEventCount = compactedItems.reduce(into: 0) { count, item in
            if case .barrier = item { return }
            count += 1
        }
    }

    private func compactedUIItem(
        at sequence: UInt64,
        retainingControlsAt retainedControlSequences: Set<UInt64>
    ) -> UIItem? {
        guard let item = uiItems[sequence] else { return nil }
        return switch item {
        case .reloadableEvent, .preview, .reloadRequired:
            .reloadRequired
        case .control where retainedControlSequences.contains(sequence), .barrier:
            item
        case .control:
            .reloadRequired
        }
    }

    private func retainedUIControlSequences() -> Set<UInt64> {
        var retained: Set<UInt64> = []
        var keys: Set<UIControlKey> = []
        guard nextUISequence > uiDequeueSequence else { return retained }

        for sequence in stride(from: nextUISequence - 1, through: uiDequeueSequence, by: -1) {
            guard retained.count < Self.maximumRetainedUIControlEventCount,
                  case let .control(key) = uiItems[sequence],
                  keys.insert(key).inserted
            else { continue }
            retained.insert(sequence)
        }
        return retained
    }

    private func uiControlKey(for event: TranscriptionEvent) -> UIControlKey {
        switch event {
        case let .finalized(segment):
            .previewState(sessionId: segment.sessionId, sourceLabel: segment.audioSource)
        case let .clearPreview(sessionId, sourceLabel):
            .previewState(sessionId: sessionId, sourceLabel: sourceLabel)
        case let .previewTranslation(sessionId, segmentID, _):
            .previewTranslation(sessionId: sessionId, segmentID: segmentID)
        case let .failure(sessionId, _, sourceLabel, _):
            .failure(sessionId: sessionId, sourceLabel: sourceLabel)
        case .preview, .translation:
            preconditionFailure("Only UI control events have a control key")
        }
    }

    private func discardPendingPreview(sessionId: UUID?, sourceLabel: String?) {
        let key = PreviewKey(sessionId: sessionId, sourceLabel: sourceLabel)
        latestPreviews[key] = nil
        previewSequences[key] = nil
    }

    func drainUIEvents() async {
        guard !isUILaneSuspended else { return }
        while !Task.isCancelled, let delivery = nextUIDelivery() {
            var shouldReload = false
            if delivery.requiresReload {
                let persistenceResult = await flushPersistenceThroughCurrentPosition()
                guard !Task.isCancelled else {
                    resumeUIBarrier(delivery.barrierID)
                    return
                }
                if case .success = persistenceResult {
                    clearDeferredUIReloadState()
                    shouldReload = true
                } else {
                    deferUIReloadUntilPersistenceRecovers()
                }
            }
            guard shouldReload || !delivery.events.isEmpty else {
                resumeUIBarrier(delivery.barrierID)
                continue
            }

            let reloadSink = uiReloadSink
            let eventSink = uiSink
            let events = delivery.events
            let performsReload = shouldReload
            let didComplete = await runBoundedUIOperation(barrierID: delivery.barrierID) {
                if performsReload {
                    await reloadSink()
                }
                if !events.isEmpty {
                    await eventSink(events)
                }
            }
            guard didComplete, !Task.isCancelled else {
                isUILaneSuspended = true
                return
            }
        }
    }

    private func nextUIDelivery() -> UIDelivery? {
        var events: [TranscriptionEvent] = []
        var requiresReload = false

        while uiDequeueSequence < nextUISequence {
            let sequence = uiDequeueSequence
            uiDequeueSequence &+= 1
            guard let item = uiItems.removeValue(forKey: sequence) else { continue }

            switch item {
            case let .reloadableEvent(event):
                pendingUIEventCount -= 1
                events.append(event)
            case let .control(key):
                pendingUIEventCount -= 1
                guard controlSequences[key] == sequence,
                      let event = latestControls.removeValue(forKey: key)
                else { continue }
                controlSequences[key] = nil
                events.append(event)
            case let .preview(key):
                pendingUIEventCount -= 1
                guard previewSequences[key] == sequence,
                      let event = latestPreviews.removeValue(forKey: key) else { continue }
                previewSequences[key] = nil
                events.append(event)
            case .reloadRequired:
                pendingUIEventCount -= 1
                requiresReload = true
            case let .barrier(continuation):
                return UIDelivery(events: events, requiresReload: requiresReload, barrierID: continuation)
            }
        }

        return events.isEmpty && !requiresReload
            ? nil
            : UIDelivery(events: events, requiresReload: requiresReload, barrierID: nil)
    }

}
