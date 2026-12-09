import CryptoKit
import DahliaDomain
import DahliaFoundation
import Foundation
import Synchronization

extension DatabricksOAuthService {
    package func accessToken(
        connectionID: UUID,
        forceRefresh: Bool = false,
        loginOnly: Bool = false,
        interactive: Bool = true
    ) async throws -> String {
        let connection = try connection(id: connectionID)
        try Task.checkCancellation()
        let waiter = UUID()
        if !interactive, let operation = pending[connectionID], operation.interactive, !operation.isFinished {
            // Observe an interactive operation without holding it: only interactive callers keep a browser login alive.
            let token = try await waitForToken(operation, waiter: nil)
            try Task.checkCancellation()
            _ = try self.connection(id: connectionID)
            return token
        }
        if let operation = pending[connectionID], operation.addWaiter(waiter) {
            if loginOnly, !operation.loginOnly {
                // An explicit sign-in must still open the browser after a pending refresh.
                _ = try? await waitForToken(operation, waiter: waiter)
                try Task.checkCancellation()
                if pending[connectionID]?.generation == operation.generation { pending[connectionID] = nil }
                return try await accessToken(connectionID: connectionID, forceRefresh: forceRefresh, loginOnly: true)
            }
            if interactive, !operation.interactive {
                // An unattended refresh must not deny this caller the browser login it may need.
                do {
                    let token = try await waitForToken(operation, waiter: waiter)
                    try Task.checkCancellation()
                    _ = try self.connection(id: connectionID)
                    return token
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    try Task.checkCancellation()
                    if pending[connectionID]?.generation == operation.generation { pending[connectionID] = nil }
                    return try await accessToken(connectionID: connectionID, forceRefresh: true, loginOnly: loginOnly)
                }
            }
            let token = try await waitForToken(operation, waiter: waiter)
            try Task.checkCancellation()
            _ = try self.connection(id: connectionID)
            return token
        }
        if !loginOnly, !forceRefresh, let cached = accessTokens[connectionID], cached.expirationDate.timeIntervalSinceNow > 60 {
            return cached.token
        }
        let old = try storage.loadCredential(connectionID)
        if !loginOnly, !forceRefresh, let old, old.expirationDate.timeIntervalSinceNow > 60 {
            accessTokens[connectionID] = (old.accessToken, old.expirationDate)
            return old.accessToken
        }
        let generation = UUID()
        generations[connectionID] = generation
        let task = Task {
            let updated = try await refreshCredential(old, connection: connection, loginOnly: loginOnly, interactive: interactive)
            try Task.checkCancellation()
            guard self.generations[connectionID] == generation else { throw CancellationError() }
            _ = try self.connection(id: connectionID)
            try self.storage.saveCredential(connectionID, updated)
            self.accessTokens[connectionID] = (updated.accessToken, updated.expirationDate)
            return updated.accessToken
        }
        let operation = Pending(
            connectionID: connectionID, task: task, loginOnly: loginOnly, interactive: interactive, generation: generation, waiter: waiter
        )
        pending[connectionID] = operation
        let token = try await waitForToken(operation, waiter: waiter)
        try Task.checkCancellation()
        _ = try self.connection(id: connectionID)
        return token
    }

    /// A nil `waiter` observes the operation without keeping it from being cancelled.
    private func waitForToken(_ operation: Pending, waiter: UUID?) async throws -> String {
        defer {
            if let waiter { operation.removeWaiter(waiter) }
            if pending[operation.connectionID]?.generation == operation.generation, operation.isFinished {
                pending[operation.connectionID] = nil
            }
        }
        return try await withTaskCancellationHandler {
            let (results, continuation) = AsyncStream<Result<String, Error>>.makeStream()
            Task {
                await continuation.yield(operation.task.result)
                continuation.finish()
            }
            for await result in results {
                try Task.checkCancellation()
                return try result.get()
            }
            throw CancellationError()
        } onCancel: { if let waiter { operation.removeWaiter(waiter) } }
    }

    private func refreshCredential(
        _ old: DatabricksOAuthCredential?, connection: DatabricksConnection, loginOnly: Bool, interactive: Bool
    ) async throws -> DatabricksOAuthCredential {
        let updated: DatabricksOAuthCredential
        if !loginOnly, let old {
            do {
                updated = try await requestToken(endpoint: old.tokenEndpoint, workspace: connection.host, parameters: [
                    "grant_type": "refresh_token", "client_id": Self.clientID, "refresh_token": old.refreshToken,
                ], previousRefreshToken: old.refreshToken)
            } catch is CancellationError { throw CancellationError() } catch {
                try Task.checkCancellation()
                guard interactive else { throw error }
                updated = try await login(connection)
            }
        } else {
            guard interactive else { throw OAuthError.noCredential }
            updated = try await login(connection)
        }
        return updated
    }

}
