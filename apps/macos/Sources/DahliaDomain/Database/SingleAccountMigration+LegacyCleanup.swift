import DahliaFoundation
import Foundation

package extension SingleAccountMigration {
    var legacyRecoveryDirectory: URL {
        locator.legacyAgentURL(accountKey: Self.accountKey)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "MigrationArchive/SingleAccount", directoryHint: .isDirectory)
    }

    /// Destination-wins merging can leave unique source files. Move the complete source, never delete by assumption.
    func archiveLegacyData(from source: UUID?) throws {
        let manager = FileManager.default
        let accountKeys = source.map { [$0.uuidString.lowercased(), Self.accountKey] } ?? [Self.accountKey]
        for key in accountKeys {
            let original = locator.legacyAgentURL(accountKey: key)
            guard manager.fileExists(atPath: original.path) else { continue }
            try PiAgentDirectoryLocator.createPrivateDirectory(legacyRecoveryDirectory)
            let archived = legacyRecoveryDirectory.appending(path: "\(key)-\(UUID.v7().uuidString)", directoryHint: .isDirectory)
            try moveLegacyItem(original, archived)
        }
        guard let source else { return }
        let suffix = "." + source.uuidString.lowercased()
        // Provider-scoped keys can share this UUID. Only retired app-account settings belong to this cleanup.
        let legacyBases: Set = [
            "piLaunch", "piWorkingDirectory", "piFileAccess", "useManagedPi", "piExecutablePath", "piNpmRegistry",
            "chatCustomInstructions", "summaryCustomInstructionsEnabled", "agentGatewayModels", "userProfileFilePath",
            "autoReviewTriage", "autoReviewModel",
            "meetingSettings", "accountInferenceSettings", "accountInferenceSettings.databricks",
            "enabledCalendarSources", "omnigentConnection", "googleCalendarSelectedCalendarIDs",
            "agentMCPs", "agentMemoryEnabled", "agentAutoLearningEnabled", "agentSkillReviewEnabled", "agentMemoryReviewEnabled",
            "agentMemoryReviewInterval", "agentSkillReviewInterval", "agentReviewModel.memory", "agentReviewModel.skill",
            "agentReviewEffort.memory", "agentReviewEffort.skill", "agentSkillCuratorEnabled", "agentSkillCuratorIntervalHours",
            "agentSkillCuratorArchiveAfterDays", "agentSkillCuratorConsolidate", "agentSkillCuratorModel", "agentSkillCuratorEffort",
        ]
        let retired = defaults.propertyListSnapshot.filter { key, _ in
            key.hasSuffix(suffix) && legacyBases.contains(String(key.dropLast(suffix.count)))
        }
        guard !retired.isEmpty else { return }
        try PiAgentDirectoryLocator.createPrivateDirectory(legacyRecoveryDirectory)
        let archive = legacyRecoveryDirectory.appending(path: "settings-\(UUID.v7().uuidString).plist")
        let data = try PropertyListSerialization.data(fromPropertyList: retired, format: .binary, options: 0)
        try data.write(to: archive, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: archive.path)
        for key in retired.keys {
            defaults.remove(for: PreferenceKey<Any>(key))
        }
    }
}
