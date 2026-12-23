import DahliaFoundation
import Foundation

package actor BatchTranscriptionConcurrencyLimiter {
    private struct Waiter {
        package let id: UUID
        package let continuation: CheckedContinuation<Void, Error>

        package init(id: UUID, continuation: CheckedContinuation<Void, Error>) {
            self.id = id
            self.continuation = continuation
        }
    }

    private var limit: Int
    private var activeCount = 0
    private var waiters: [Waiter] = []

    package init(limit: Int) {
        self.limit = max(1, limit)
    }

    package func perform<T: Sendable>(
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await acquire()
        defer { release() }
        try Task.checkCancellation()
        return try await operation()
    }

    package func performWithoutCancellation<T: Sendable>(
        _ operation: @escaping @Sendable () async -> T
    ) async -> T {
        await acquireWithoutCancellation()
        defer { release() }
        return await operation()
    }

    package func reduceLimit(to newLimit: Int) {
        limit = min(limit, max(1, newLimit))
        resumeWaitersIfPossible()
    }

    package func resetLimit(to newLimit: Int) {
        limit = max(1, newLimit)
        resumeWaitersIfPossible()
    }

    package func currentLimit() -> Int {
        limit
    }

    private func acquire() async throws {
        try Task.checkCancellation()
        if activeCount < limit {
            activeCount += 1
            return
        }
        let id = UUID.v7()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    waiters.append(Waiter(id: id, continuation: continuation))
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: id) }
        }
    }

    private func acquireWithoutCancellation() async {
        if activeCount < limit {
            activeCount += 1
            return
        }
        let id = UUID.v7()
        // This path is reserved for cleanup. It must reach the underlying unload even when
        // the queue processor itself was cancelled.
        _ = try? await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            waiters.append(Waiter(id: id, continuation: continuation))
        }
    }

    private func release() {
        activeCount = max(0, activeCount - 1)
        resumeWaitersIfPossible()
    }

    private func resumeWaitersIfPossible() {
        while activeCount < limit, !waiters.isEmpty {
            activeCount += 1
            waiters.removeFirst().continuation.resume()
        }
    }

    private func cancelWaiter(id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }
}
