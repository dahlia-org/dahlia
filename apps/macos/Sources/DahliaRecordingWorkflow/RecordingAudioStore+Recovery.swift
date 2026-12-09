@preconcurrency import AVFoundation
import CryptoKit
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import Darwin
import Foundation
import os

extension RecordingAudioStore {

    /// Reconciles persisted segment state only when this process can prove exclusive
    /// ownership of the corresponding recording session.
    package func reconcileStartup() async -> ReconciliationResult {
        var result = ReconciliationResult()
        let sessionIds = await (try? metadata.sessionIDs()) ?? []

        for sessionId in sessionIds {
            let lease: AdvisoryFileLock
            do {
                lease = try await acquireTemporarySessionLease(sessionId: sessionId)
            } catch RecordingAudioStoreError.activeSession {
                result.skippedActiveSessionCount += 1
                continue
            } catch {
                continue
            }

            let segmentIds = await (try? metadata.segmentIDs(sessionId: sessionId)) ?? []
            for segmentId in segmentIds {
                do {
                    let changedState = try await reconcile(segmentId: segmentId)
                    switch changedState {
                    case .ready:
                        result.recoveredSegmentCount += 1
                    case .failed:
                        result.failedSegmentCount += 1
                    case .purged:
                        result.purgedSegmentCount += 1
                    default:
                        break
                    }
                } catch {
                    // Access denial and unavailable storage are retryable. Preserve the
                    // persisted state and payload instead of collapsing them to missing.
                }
            }
            try? await reconcileSessionState(sessionId: sessionId)
            withExtendedLifetime(lease) {}
        }
        result.orphanCount = await (try? recordOrphans()) ?? 0
        return result
    }

    func reconcileSessionState(sessionId: UUID) async throws {
        try await metadata.reconcileSession(sessionId: sessionId)
    }
}
