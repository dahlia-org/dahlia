import DahliaFoundation
import Foundation

package extension BackupService {
    init(
        dbQueue: AppDataStore,
        applicationSupportURL: URL = DahliaApplicationSupport.currentDirectoryURL,
        fileManager: FileManager = .default,
        appVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development",
        appBuild: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "development"
    ) {
        self.init(
            dbQueue: dbQueue.writer,
            applicationSupportURL: applicationSupportURL,
            fileManager: fileManager,
            appVersion: appVersion,
            appBuild: appBuild
        )
    }

    nonisolated static func createGeneration(
        workspaceIds: Set<UUID>,
        dbQueue: AppDataStore,
        directoryURL: URL,
        reason: BackupMetadata.Reason,
        appVersion: String,
        appBuild: String,
        fileStoreDirectory: URL? = nil
    ) throws -> BackupGeneration {
        try createGeneration(
            workspaceIds: workspaceIds,
            dbQueue: dbQueue.writer,
            directoryURL: directoryURL,
            reason: reason,
            appVersion: appVersion,
            appBuild: appBuild,
            fileStoreDirectory: fileStoreDirectory
        )
    }
}
