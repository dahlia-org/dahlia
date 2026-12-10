import DahliaDomain
import DahliaFoundation
import Dispatch
import Foundation

package actor BackgroundJobWorker {
    package typealias FailureReporter = @Sendable (SearchFailureDiagnostic) -> Void

    private let store: SearchIndexStore
    private let screenshotAnalyzer: any ScreenshotAnalyzing
    private let imageSettingsResolver: @Sendable (SearchIndexStore.Workspace) -> WorkspaceGenerationSettings.ImageAnalysis
    private let failureReporter: FailureReporter
    private var reportedFailures: Set<SearchFailureDiagnostic> = []
    private var workerTask: Task<Void, Never>?
    private var observationDrainTask: Task<Void, Never>?
    private var activeDrainTask: Task<Void, Never>?
    private var activeDrainID: UUID?
    private var jobObservation: (@Sendable () -> Void)?
    private var isDraining = false
    private var isPaused = false
    private var drainWaiters: [CheckedContinuation<Void, Never>] = []
    private var didValidateAnalyzer = false
    private var preparedDictionary: SearchIndexStore.PreparedDictionary?
    private var isChangingDictionary = false
    private var lastDivergenceCheckAt: Date?
    private var hasStarted = false
    private var shouldRecoverLegacyFailure = false
    private var scheduledRetryAt: Date?
    private var pendingJobReleases: [PendingJobRelease] = []

    private static let divergenceCheckInterval: TimeInterval = 15 * 60

    package init(
        store: SearchIndexStore,
        screenshotAnalyzer: any ScreenshotAnalyzing,
        imageSettingsResolver: @escaping @Sendable (SearchIndexStore.Workspace) -> WorkspaceGenerationSettings.ImageAnalysis,
        failureReporter: @escaping FailureReporter
    ) {
        self.store = store
        self.screenshotAnalyzer = screenshotAnalyzer
        self.imageSettingsResolver = imageSettingsResolver
        self.failureReporter = failureReporter
    }

    package func start() async {
        guard workerTask == nil else { return }
        isPaused = false
        if !hasStarted {
            hasStarted = true
            shouldRecoverLegacyFailure = true
        }
        jobObservation = store.observeJobs { [weak self] in
            Task { await self?.scheduleObservationDrain() }
        }
        workerTask = Task(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                await self?.drainScheduledWork()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    package func stop() async {
        isPaused = true
        let tasks = [workerTask, observationDrainTask, activeDrainTask].compactMap(\.self)
        tasks.forEach { $0.cancel() }
        workerTask = nil
        observationDrainTask = nil
        jobObservation?()
        jobObservation = nil
        for task in tasks {
            await task.value
        }
        activeDrainTask = nil
        if isDraining {
            await withCheckedContinuation { drainWaiters.append($0) }
        }
    }

    package func requestRebuild() async throws {
        scheduledRetryAt = nil
        try await store.requestRebuild()
        await drain()
    }

    package func changeSearchDictionaries(_ configuration: SearchIndexStore.DictionaryConfiguration) async throws {
        guard !isChangingDictionary else { throw SearchIndexError.analyzerMismatch }
        // Validate before touching the active settings or index. This runs off MainActor.
        let prepared = try SearchIndexStore.prepare(configuration)
        isChangingDictionary = true
        if let activeDrainTask { await activeDrainTask.value }
        activeDrainTask = nil
        activeDrainID = nil
        scheduledRetryAt = nil
        do {
            try await store.changeSearchDictionaries(configuration)
            preparedDictionary = prepared
            didValidateAnalyzer = false
        } catch {
            isChangingDictionary = false
            throw error
        }
        isChangingDictionary = false
        await drain()
    }

    package func drain() async {
        await runDrain(checksDivergence: true)
    }

    private func drainScheduledWork() async {
        guard workerTask != nil, !isPaused else { return }
        let now = Date()
        guard scheduledRetryAt.map({ now >= $0 }) ?? true else { return }
        let checksDivergence = lastDivergenceCheckAt.map {
            now.timeIntervalSince($0) >= Self.divergenceCheckInterval
        } ?? true
        await runDrain(checksDivergence: checksDivergence)
    }

    private func runDrain(checksDivergence: Bool) async {
        guard !isChangingDictionary else { return }
        if let activeDrainTask {
            await activeDrainTask.value
            return
        }
        let task = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            await self.performDrain(checksDivergence: checksDivergence)
        }
        let drainID = UUID.v7()
        activeDrainID = drainID
        activeDrainTask = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if activeDrainID == drainID {
            activeDrainTask = nil
            activeDrainID = nil
        }
    }

    private func performDrain(checksDivergence: Bool) async {
        guard !isDraining, !isPaused else { return }
        isDraining = true
        defer {
            isDraining = false
            drainWaiters.forEach { $0.resume() }
            drainWaiters.removeAll()
        }
        do {
            while let release = pendingJobReleases.first {
                try await persistRelease(release)
                pendingJobReleases.removeFirst()
            }
            if shouldRecoverLegacyFailure {
                try await store.recoverLegacyFailure()
                shouldRecoverLegacyFailure = false
            }
            let phase = try await indexPhase()
            if phase == "failed" {
                try await drainCleanupJobs()
                return
            }
            try await validateAnalyzer()
            if try await needsRebuild(phase: phase, checksDivergence: checksDivergence) {
                try await rebuild()
            }
            try await processClaimedJobs()
            if scheduledRetryAt != nil {
                try await store.clearTransientFailure()
                scheduledRetryAt = nil
            }
        } catch is CancellationError {
        } catch {
            guard !isPaused, !Task.isCancelled else { return }
            reportFailure(error, operation: .indexing)
            let transient = Self.isTransientDatabaseError(error)
            if transient { scheduledRetryAt = Date().addingTimeInterval(30) }
            try? await recordFailure(error, transient: transient)
        }
    }

    private func processGroup(_ jobs: [SearchIndexJob]) async throws -> Bool {
        do {
            try checkCanContinue()
            if jobs.first?.targetKind == "screenshotAnalysis" {
                return try await processScreenshotJobsConcurrently(jobs)
            } else {
                try await process(jobs)
                try await complete(jobs)
            }
        } catch is CancellationError {
            try? await release(jobs)
        } catch {
            reportFailure(error, operation: jobs.first?.targetKind == "screenshotAnalysis" ? .imageAnalysis : .indexing)
            if Self.isTransientDatabaseError(error) {
                try await release(jobs, retryAt: Date().addingTimeInterval(30), errorCode: Self.errorCode(error))
            } else {
                for job in jobs {
                    try await fail(job, error: error)
                }
            }
        }
        return false
    }

    private func drainCleanupJobs() async throws {
        while !isPaused, let jobs = try await claimNextJobs(cleanupOnly: true) {
            do {
                try await process(jobs)
                try await complete(jobs)
            } catch is CancellationError {
                try await release(jobs)
                return
            } catch {
                for job in jobs {
                    try await fail(job, error: error)
                }
            }
        }
    }

    private func scheduleObservationDrain() {
        guard !isPaused, observationDrainTask == nil else { return }
        observationDrainTask = Task(priority: .utility) { [weak self] in
            await self?.runObservationDrain()
        }
    }

    private func runObservationDrain() async {
        await drainScheduledWork()
        observationDrainTask = nil
    }

    private func indexPhase() async throws -> String? {
        try await store.indexPhase()
    }

    private func validateAnalyzer() async throws {
        guard !didValidateAnalyzer else { return }
        preparedDictionary = try await SearchIndexStore.prepare(store.analyzerConfiguration())
        didValidateAnalyzer = true
    }

    private func needsRebuild(phase: String?, checksDivergence: Bool) async throws -> Bool {
        let needed = try await store.needsRebuild(phase: phase, checksDivergence: checksDivergence)
        if phase == "ready", checksDivergence { lastDivergenceCheckAt = .now }
        return needed
    }

    private func rebuild() async throws {
        try await store.rebuild { try await self.checkCanContinue() }
        lastDivergenceCheckAt = .now
    }

    private func checkCanContinue() throws {
        guard !isPaused else { throw CancellationError() }
        try Task.checkCancellation()
    }

    package func claimNextJobs(
        cleanupOnly: Bool = false,
        maximumCount: Int = 2,
        allowsSearch: Bool = true
    ) async throws -> [SearchIndexJob]? {
        try await store.claimNextJobs(cleanupOnly: cleanupOnly, maximumCount: maximumCount, allowsSearch: allowsSearch)
    }

    private func process(_ jobs: [SearchIndexJob]) async throws {
        try await store.process(jobs)
    }

    private func currentGeneration() async throws -> Int {
        try await store.currentGeneration()
    }

}

extension BackgroundJobWorker {
    package func processScreenshotJobsConcurrently(_ jobs: [SearchIndexJob]) async throws -> Bool {
        let routing = try await store.screenshotInputs(jobs, settings: imageSettingsResolver)
        let inputs = routing
        var outcomes = jobs.compactMap { job in
            inputs[job.targetID] == nil ? ScreenshotJobOutcome.missing(job) : nil
        }
        var prerequisiteError: (any Error)?
        await withTaskGroup(of: ScreenshotJobOutcome.self) { group in
            for job in jobs {
                guard let input = inputs[job.targetID] else { continue }
                group.addTask(priority: .utility) { [screenshotAnalyzer] in
                    do {
                        let results = try await screenshotAnalyzer.analyze([input])
                        try Task.checkCancellation()
                        return .success(job, results)
                    } catch is CancellationError {
                        return .cancelled
                    } catch {
                        return .failure(job, error)
                    }
                }
            }
            for await outcome in group {
                outcomes.append(outcome)
                if case let .failure(_, error) = outcome,
                   Self.isDeferredScreenshotAnalysisError(error) {
                    prerequisiteError = prerequisiteError ?? error
                    group.cancelAll()
                }
            }
        }
        try Task.checkCancellation()

        if let prerequisiteError {
            try await deferScreenshotQueueForPrerequisite(prerequisiteError)
            return true
        }

        let generation = try await currentGeneration()
        for outcome in outcomes {
            switch outcome {
            case let .success(job, results):
                do {
                    try await store.storeScreenshotAnalyses(results, generation: generation, job: job)
                    try await complete([job])
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    try await fail(job, error: error)
                }
            case let .failure(job, error):
                try await fail(job, error: error)
            case let .missing(job):
                do {
                    try await complete([job])
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    try await fail(job, error: error)
                }
            case .cancelled:
                throw CancellationError()
            }
        }
        return false
    }

    package func storeScreenshotAnalyses(_ results: [ScreenshotAnalysis], generation: Int) async throws {
        try await store.storeScreenshotAnalyses(results, generation: generation)
    }

    private func complete(_ jobs: [SearchIndexJob]) async throws {
        try await store.complete(jobs)
    }

    private func release(_ jobs: [SearchIndexJob], retryAt: Date = .now, errorCode: String? = nil) async throws {
        let release = PendingJobRelease(jobs: jobs, retryAt: retryAt, errorCode: errorCode)
        do {
            try await persistRelease(release)
        } catch {
            if Self.isTransientDatabaseError(error) || error is CancellationError {
                pendingJobReleases.append(release)
            }
            throw error
        }
    }

    private func persistRelease(_ release: PendingJobRelease) async throws {
        try await store.persistRelease(release)
    }

    private func deferScreenshotQueueForPrerequisite(_ error: Error) async throws {
        reportFailure(error, operation: .imageAnalysis)
        try await store.deferScreenshotQueueForPrerequisite(error)
    }

    private func fail(_ job: SearchIndexJob, error: Error) async throws {
        if isPaused || Task.isCancelled {
            try await release([job])
            return
        }
        reportFailure(error, operation: job.targetKind == "screenshotAnalysis" ? .imageAnalysis : .indexing)
        if Self.isTransientDatabaseError(error) {
            try await release([job], retryAt: Date().addingTimeInterval(30), errorCode: Self.errorCode(error))
            return
        }
        try await store.fail(job, error: error)
    }

    package nonisolated static func isDeferredScreenshotAnalysisError(_ error: Error) -> Bool {
        if error is AIConfigurationError { return true }
        guard let error = error as? PiRuntimeError else { return false }
        return switch error {
        case .helperNotBundled, .piCommandNotFound, .notLoggedIn, .providerSignInRequired, .providerAuthenticationFailed,
             .requestedModelUnavailable:
            true
        default:
            false
        }
    }

    private nonisolated static func isTransientDatabaseError(_ error: Error) -> Bool {
        SearchIndexStore.isTransientDatabaseError(error)
    }

    private func reportFailure(_ error: any Error, operation: SearchFailureDiagnostic.Operation) {
        guard !isPaused, !Task.isCancelled,
              let diagnostic = SearchFailureDiagnostic(error: error, operation: operation),
              reportedFailures.insert(diagnostic).inserted else { return }
        failureReporter(diagnostic)
    }

    private nonisolated static func errorCode(_ error: Error) -> String {
        SearchIndexStore.errorCode(error)
    }

    private func recordFailure(_ error: Error, transient: Bool) async throws {
        try await store.recordFailure(error, transient: transient)
    }

    private func processClaimedJobs() async throws {
        try await withThrowingTaskGroup(of: (String, Int, Bool).self) { group in
            var active: [String: Int] = [:]
            while !isPaused, !Task.isCancelled, !isChangingDictionary {
                // Finish the claimed jobs, then rebuild before taking more image work.
                let rebuildRequested = try await indexPhase() == "pending"
                if rebuildRequested, active.values.allSatisfy({ $0 == 0 }) {
                    try await rebuild()
                }
                while !rebuildRequested, active.values.reduce(0, +) < 2 {
                    let capacity = 2 - active.values.reduce(0, +)
                    guard let jobs = try await claimNextJobs(
                        maximumCount: capacity,
                        allowsSearch: active["search", default: 0] == 0
                    ), let first = jobs.first else { break }
                    let kind = first.targetKind == "screenshotAnalysis" ? "image" : "search"
                    active[kind, default: 0] += jobs.count
                    group.addTask { [self] in
                        let deferred = try await processGroup(jobs)
                        return (kind, jobs.count, deferred)
                    }
                }
                guard let (kind, count, deferred) = try await group.next() else {
                    if try await indexPhase() == "pending" { continue }
                    break
                }
                active[kind, default: 0] -= count
                if deferred { group.cancelAll()
                    break
                }
            }
            if isPaused || Task.isCancelled { group.cancelAll() }
        }
    }

}

private enum ScreenshotJobOutcome: Sendable {
    case success(SearchIndexJob, [ScreenshotAnalysis])
    case failure(SearchIndexJob, any Error)
    case cancelled
    case missing(SearchIndexJob)

}
