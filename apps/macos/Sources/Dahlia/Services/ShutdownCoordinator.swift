import DahliaFoundation
import DahliaUI

/// Owns one ordered shutdown attempt; a persistence failure keeps the app open for retry.
@MainActor
final class ShutdownCoordinator {
    enum Failure: Error, Equatable {
        case documents
        case services(String)

        var message: String {
            switch self {
            case .documents: L10n.documentSaveFailed
            case let .services(message): message
            }
        }
    }

    private let saveDocuments: @MainActor () async throws -> Void
    private let prepareStartup: @MainActor () async -> Void
    private let drainServices: @MainActor () async -> String?
    private let stopServices: @MainActor () async -> Void
    private let stopRuntime: @MainActor () async -> Void
    private let cancelTermination: @MainActor () -> Void
    private var attempt: Task<Failure?, Never>?
    private var finished = false

    init(
        saveDocuments: @escaping @MainActor () async throws -> Void,
        prepareStartup: @escaping @MainActor () async -> Void,
        drainServices: @escaping @MainActor () async -> String?,
        stopServices: @escaping @MainActor () async -> Void,
        stopRuntime: @escaping @MainActor () async -> Void,
        cancelTermination: @escaping @MainActor () -> Void
    ) {
        self.saveDocuments = saveDocuments
        self.prepareStartup = prepareStartup
        self.drainServices = drainServices
        self.stopServices = stopServices
        self.stopRuntime = stopRuntime
        self.cancelTermination = cancelTermination
    }

    func shutdown() async -> Failure? {
        if let attempt { return await attempt.value }
        guard !finished else { return nil }
        let task = Task { () -> Failure? in
            do {
                try await saveDocuments()
            } catch {
                return .documents
            }
            await prepareStartup()
            if let message = await drainServices() {
                cancelTermination()
                return .services(message)
            }
            await stopServices()
            await stopRuntime()
            return nil
        }
        attempt = task
        let failure = await task.value
        finished = failure == nil
        attempt = nil
        return failure
    }
}
