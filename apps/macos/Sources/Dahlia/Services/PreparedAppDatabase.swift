import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation

/// Durable launch preparation completes before any feature service graph is constructed.
struct PreparedAppDatabase: Sendable {
    let database: AppDatabaseManager
    let restoreOutcome: BackupRestoreStartupOutcome
    let providerConnections: [DatabricksConnection]

    @concurrent
    static func prepare(
        preferences: PreferencesStore,
        onPhase: @escaping @MainActor @Sendable (AppStartupPhase) -> Void
    ) async throws -> Self {
        let interval = ApplicationDiagnostics.performance.beginInterval("PrepareAppDatabase")
        defer { ApplicationDiagnostics.performance.endInterval("PrepareAppDatabase", interval) }
        let (database, restoreOutcome) = try await prepareDatabase(preferences: preferences, onPhase: onPhase)
        try await SingleAccountMigration.runAtLaunch(dbQueue: database.dataStore, preferences: preferences.access)
        let connections = try DatabricksOAuthStorage.local(database: { database.dataStore }).loadConnections()
        return Self(database: database, restoreOutcome: restoreOutcome, providerConnections: connections)
    }

    @concurrent
    static func prepareDatabase(
        applicationSupportURL: URL = DahliaApplicationSupport.currentDirectoryURL,
        databaseURL: URL = AppDatabaseManager.databaseURL,
        preferences: PreferencesStore? = nil,
        onPhase: @escaping @MainActor @Sendable (AppStartupPhase) -> Void
    ) async throws -> (AppDatabaseManager, BackupRestoreStartupOutcome) {
        do {
            try BackupService.removeAbandonedTransfers(applicationSupportURL: applicationSupportURL)
        } catch {
            AppLogger(category: "Backup").error("Could not remove abandoned backup transfers")
        }
        let fileManager = FileManager.default
        let recoveryURL = databaseURL.deletingLastPathComponent()
            .appending(path: BackupRestoreStartupProcessor.recoveryFilename)
        if fileManager.fileExists(atPath: BackupService.pendingRestoreURL(applicationSupportURL: applicationSupportURL).path)
            || fileManager.fileExists(atPath: recoveryURL.path) {
            await onPhase(.restoring)
        }
        let outcome = BackupRestoreStartupProcessor.applyPendingRestore(
            applicationSupportURL: applicationSupportURL,
            databaseURL: databaseURL
        )
        if case .completed = outcome {
            // Restored screenshots may predate local conversion; invalidate only this installation's marker.
            await preferences?.remove(for: ScreenshotContentProvider.localScreenshotConversionCompletedKey)
        }
        // Never create/open a replacement DB while the original still awaits recovery.
        guard !fileManager.fileExists(atPath: recoveryURL.path) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        await onPhase(.preparing)
        let existed = fileManager.fileExists(atPath: databaseURL.path)
        let onMigration: @Sendable () -> Void = {
            guard existed else { return }
            Task { @MainActor in onPhase(.updating) }
        }
        let database = if databaseURL == AppDatabaseManager.databaseURL {
            try AppDatabaseManager(onMigration: onMigration)
        } else {
            try AppDatabaseManager(path: databaseURL.path, usesDatabasePool: true, onMigration: onMigration)
        }
        try await MeetingDeletionStore(database: database.dataStore).recoverInterruptedAudioDeletions(
            managedRootURL: applicationSupportURL.appending(path: "BatchAudio", directoryHint: .isDirectory)
        )
        return (database, outcome)
    }
}
