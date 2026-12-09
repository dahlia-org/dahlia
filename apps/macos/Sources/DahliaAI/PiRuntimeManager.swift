import DahliaDomain
import Foundation

package enum PiProcessMode: String, Sendable {
    case control, summary, chat, skills
}

/// Owns child-process admission, bounded startup retries, and every admitted process's cleanup.
package actor PiRuntimeManager {
    private struct Entry {
        let connection: PiRPCConnection
        let mode: PiProcessMode
        let prompts: PiPromptFiles
        let telemetrySecret: String?
    }

    private var connections: [ObjectIdentifier: Entry] = [:]
    private var isShuttingDown = false
    private let revokeTelemetry: @Sendable (String) async -> Void

    package init(revokeTelemetry: @escaping @Sendable (String) async -> Void) {
        self.revokeTelemetry = revokeTelemetry
    }

    /// An attempt returns nil after closing a process whose launch configuration became stale.
    package func connect(attempt: @Sendable () async throws -> PiRPCConnection?) async throws -> PiRPCConnection {
        for _ in 0 ..< 3 {
            try Task.checkCancellation()
            guard !isShuttingDown else { throw CancellationError() }
            if let connection = try await attempt() {
                do {
                    try Task.checkCancellation()
                    guard !isShuttingDown else { throw CancellationError() }
                    return connection
                } catch {
                    await close(connection)
                    throw error
                }
            }
        }
        throw AIConfigurationError.accountNotReady
    }

    /// The caller owns cleanup until this non-suspending admission succeeds.
    package func admit(_ connection: PiRPCConnection, mode: PiProcessMode, prompts: PiPromptFiles, telemetrySecret: String?) throws {
        try Task.checkCancellation()
        guard !isShuttingDown else { throw CancellationError() }
        connections[ObjectIdentifier(connection)] = Entry(connection: connection, mode: mode, prompts: prompts, telemetrySecret: telemetrySecret)
    }

    package func hasCurrentTracing(_ connection: PiRPCConnection, check: @Sendable (String?) async -> Bool) async -> Bool {
        await check(connections[ObjectIdentifier(connection)]?.telemetrySecret)
    }

    package func close(_ connection: PiRPCConnection) async {
        let entry = connections.removeValue(forKey: ObjectIdentifier(connection))
        entry?.prompts.remove()
        await connection.close()
        if let secret = entry?.telemetrySecret { await revokeTelemetry(secret) }
    }

    package func closeAll(mode: PiProcessMode? = nil) async {
        let closing = connections.values.filter { mode == nil || $0.mode == mode }
        for entry in closing {
            await close(entry.connection)
        }
    }

    package func shutdown() async {
        isShuttingDown = true
        await closeAll()
    }
}
