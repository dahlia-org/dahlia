import DahliaCapture
import DahliaDomain
import DahliaFoundation
import Foundation
import os
import Speech

extension BatchTranscriptionCoordinator {
    func transcribeConcurrently(
        workItems: [TranscriptionWorkItem],
        meetingId: UUID,
        sessionId: UUID,
        totalFileCount: Int
    ) async throws -> [TranscriptionWorkResult] {
        try await withThrowingTaskGroup(of: TranscriptionWorkResult.self) { group in
            let progressTracker = BatchTranscriptionFileProgressTracker(workItems: workItems)
            let reportFileConsumed: @Sendable (Int, Int) async -> Void = { [weak self] workItemIndex, fileIndex in
                guard let completedFileCount = await progressTracker.consume(
                    workItemIndex: workItemIndex,
                    fileIndex: fileIndex
                ) else { return }
                await self?.enqueueProgressNotification(
                    meetingId: meetingId,
                    sessionId: sessionId,
                    completedFileCount: completedFileCount,
                    totalFileCount: totalFileCount
                )
            }
            let initialCount = min(BatchTranscriptionConcurrency.appleSpeechMaximum, workItems.count)
            for workItem in workItems.prefix(initialCount) {
                group.addTask { [self] in
                    try await transcribe(
                        workItem: workItem,
                        onFileConsumed: { fileIndex in
                            await reportFileConsumed(workItem.index, fileIndex)
                        }
                    )
                }
            }

            var nextIndex = initialCount
            var results: [TranscriptionWorkResult] = []
            do {
                while let result = try await group.next() {
                    results.append(result)
                    if nextIndex < workItems.count {
                        let workItem = workItems[nextIndex]
                        nextIndex += 1
                        group.addTask { [self] in
                            try await transcribe(
                                workItem: workItem,
                                onFileConsumed: { fileIndex in
                                    await reportFileConsumed(workItem.index, fileIndex)
                                }
                            )
                        }
                    }
                }
                await finishProgressNotifications()
                return results
            } catch {
                group.cancelAll()
                await finishProgressNotifications()
                throw error
            }
        }
    }

    private func enqueueProgressNotification(
        meetingId: UUID,
        sessionId: UUID,
        completedFileCount: Int,
        totalFileCount: Int
    ) {
        pendingProgressUpdate = recordProgress(
            meetingId: meetingId,
            sessionId: sessionId,
            completedFileCount: completedFileCount,
            totalFileCount: totalFileCount
        )
        guard progressNotificationTask == nil else { return }
        progressNotificationTask = Task { [weak self] in
            await self?.deliverPendingProgressUpdates()
        }
    }

    private func deliverPendingProgressUpdates() async {
        while let update = pendingProgressUpdate {
            pendingProgressUpdate = nil
            await onStateChange(update)
        }
        progressNotificationTask = nil
    }

    private func finishProgressNotifications() async {
        await progressNotificationTask?.value
    }

    func notifyProgress(
        meetingId: UUID,
        sessionId: UUID,
        completedFileCount: Int,
        totalFileCount: Int
    ) async {
        let update = recordProgress(
            meetingId: meetingId,
            sessionId: sessionId,
            completedFileCount: completedFileCount,
            totalFileCount: totalFileCount
        )
        await onStateChange(update)
    }

    private func recordProgress(
        meetingId: UUID,
        sessionId: UUID,
        completedFileCount: Int,
        totalFileCount: Int
    ) -> BatchTranscriptionUpdate {
        let progress = BatchTranscriptionProgress(
            completedFileCount: completedFileCount,
            totalFileCount: totalFileCount
        )
        runningProgress = progress
        return BatchTranscriptionUpdate(
            meetingId: meetingId,
            state: .running(sessionId: sessionId, progress: progress)
        )
    }

}
