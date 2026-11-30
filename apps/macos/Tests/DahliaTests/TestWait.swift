import Foundation
import GRDB
@testable import Dahlia

/// Deadline shared by the polling waits in this test target.
///
/// Every wait in this target resolves in milliseconds once the process is healthy, so this
/// deadline exists only to describe a genuine hang.
let testPollTimeout = Duration.seconds(15)

let testSupportedSpeechLocales = [Locale(identifier: "ja_JP"), Locale(identifier: "en_US")]

struct TestBatchSpeechRecognizer: BatchSpeechRecognizing {
    func recognize(audioURL _: URL, locale _: Locale) async throws -> [BatchSpeechRecognition] { [] }

    func recognize(audioSlices _: [BatchSpeechAudioSlice], locale _: Locale) async throws -> [BatchSpeechRecognition] {
        []
    }
}

/// Polls `condition` until it holds or `timeout` elapses, and reports whether it held.
///
/// Prefer this over a hand-rolled deadline loop, and never over `Task.yield()` spinning, which
/// keeps the caller's executor busy for the whole wait. Inheriting `#isolation` lets `@MainActor`
/// suites and non-isolated suites share one implementation.
func pollUntil(
    timeout: Duration = testPollTimeout,
    interval: Duration = .milliseconds(10),
    isolation _: isolated (any Actor)? = #isolation,
    _ condition: () async -> Bool
) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline, !Task.isCancelled {
        if await condition() { return true }
        try? await Task.sleep(for: interval)
    }
    return await condition()
}

extension AppDatabaseManager {
    /// Opens a new database file that only the calling test owns, cloned from the migrated in-memory schema.
    ///
    /// A fresh file otherwise replays every migration, which dominated the suite's CPU time. Tests of
    /// initialization, migration, or an existing file keep using `init(path:)`.
    static func migratedFile(path: String, usesDatabasePool: Bool = false) throws -> AppDatabaseManager {
        try AppDatabaseManager(path: ":memory:").dbQueue.backup(to: DatabaseQueue(path: path))
        return try AppDatabaseManager(path: path, usesDatabasePool: usesDatabasePool)
    }
}
