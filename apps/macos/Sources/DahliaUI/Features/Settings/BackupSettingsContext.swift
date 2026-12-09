import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts

/// Prepared backup feature owners; the view receives no persistence connection.
@MainActor
package struct BackupSettingsContext {
    package let storage: BackupStorageModel
    package let model: BackupSettingsViewModel
    package let isAvailable: Bool

    package init(storage: BackupStorageModel, model: BackupSettingsViewModel, isAvailable: Bool) {
        self.storage = storage
        self.model = model
        self.isAvailable = isAvailable
    }
}

package extension SidebarViewModel {
    func backupSettings(resources: ResourceLocator, oauth: DatabricksOAuthService, restoreState: BackupRestoreState) -> BackupSettingsContext {
        BackupSettingsContext(
            storage: BackupStorageModel(
                resources: resources,
                repository: dbQueue.map { ProviderAccountSettingsStore(dbQueue: $0, changes: oauth.directory.settingsChanges) },
                oauth: oauth
            ),
            model: BackupSettingsViewModel(dbQueue: dbQueue, restoreState: restoreState),
            isAvailable: dbQueue != nil
        )
    }
}
