import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import DahliaUI
import Foundation

/// Durable launch preparation completes before any feature service graph is constructed.
struct PreparedAppDatabase: Sendable {
    let database: AppDatabaseManager
    let restoreOutcome: BackupRestoreStartupOutcome
    let providerConnections: [DatabricksConnection]

    @concurrent
    static func prepare(
        preferences: PreferencesStore,
        onPhase: @escaping @MainActor @Sendable (AppStartupModel.Phase) -> Void
    ) async throws -> Self {
        let interval = ApplicationDiagnostics.performance.beginInterval("PrepareAppDatabase")
        defer { ApplicationDiagnostics.performance.endInterval("PrepareAppDatabase", interval) }
        let (database, restoreOutcome) = try await AppStartupModel.prepareDatabase(preferences: preferences, onPhase: onPhase)
        try await SingleAccountMigration.runAtLaunch(dbQueue: database.dataStore, preferences: preferences.access)
        let connections = try DatabricksOAuthStorage.local(database: { database.dataStore }).loadConnections()
        return Self(database: database, restoreOutcome: restoreOutcome, providerConnections: connections)
    }
}
