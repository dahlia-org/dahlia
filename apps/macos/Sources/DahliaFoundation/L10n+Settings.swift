import Foundation

public extension L10n {

    // MARK: - Settings

    static var general: String { String(localized: "General", bundle: bundle) }
    static var permissions: String { String(localized: "Permissions", bundle: bundle) }
    static var permissionGuideDescription: String { String(
        localized: "Review the macOS permissions Dahlia uses. Each permission controls a different feature and can be changed at any time.",
        bundle: bundle
    ) }
    static var permissionGuideCompleteInSettings: String { String(localized: "permissions.guide.completeInSettings", bundle: bundle) }
    static var permissionGuideDragAudio: String { String(localized: "permissions.guide.dragAudio", bundle: bundle) }
    static var permissionGuideDragScreen: String { String(localized: "permissions.guide.dragScreen", bundle: bundle) }
    static var permissionGuideAlternative: String { String(localized: "permissions.guide.alternative", bundle: bundle) }
    static var permissionGuideEnable: String { String(localized: "permissions.guide.enable", bundle: bundle) }
    static var permissionGuideCalendar: String { String(localized: "permissions.guide.calendar", bundle: bundle) }
    static var systemAudioPermission: String { String(localized: "permissions.systemAudio.title", bundle: bundle) }
    static var systemAudioPermissionDescription: String { String(localized: "permissions.systemAudio.description", bundle: bundle) }
    static var systemAudioPermissionFooter: String { String(localized: "permissions.systemAudio.footer", bundle: bundle) }
    static var systemAudioPermissionReviewGuidance: String { String(localized: "permissions.systemAudio.reviewGuidance", bundle: bundle) }
    static var systemAudioPermissionDeniedGuidance: String { String(localized: "permissions.systemAudio.deniedGuidance", bundle: bundle) }
    static var screenRecordingPermission: String { String(localized: "permissions.screenRecording.title", bundle: bundle) }
    static var screenRecordingPermissionDescription: String { String(localized: "permissions.screenRecording.description", bundle: bundle) }
    static var screenRecordingPermissionFooter: String { String(localized: "permissions.screenRecording.footer", bundle: bundle) }
    static var microphonePermission: String { String(localized: "Microphone Permission", bundle: bundle) }
    static var microphonePermissionDescription: String { String(
        localized: "Allows Dahlia to capture and transcribe your voice from the selected microphone.",
        bundle: bundle
    ) }
    static var calendarPermission: String { String(localized: "macOS Calendar Permission", bundle: bundle) }
    static var calendarPermissionDescription: String { String(
        localized: "Allows Dahlia to read events from calendars selected in Calendar settings.",
        bundle: bundle
    ) }
    static var calendarPermissionFooter: String { String(
        localized: "Optional. Google Calendar does not use this macOS permission.",
        bundle: bundle
    ) }
    static var permissionNotDetermined: String { String(localized: "Not Requested", bundle: bundle) }
    static var permissionRequiresReview: String { String(localized: "Needs Review", bundle: bundle) }
    static var permissionGranted: String { String(localized: "Permission Granted", bundle: bundle) }
    static var permissionDenied: String { String(localized: "Permission Denied", bundle: bundle) }
    static var permissionRestricted: String { String(localized: "Restricted", bundle: bundle) }
    static var allowAccess: String { String(localized: "Allow Access", bundle: bundle) }
    static var checkAccess: String { String(localized: "Check Access", bundle: bundle) }
    static var openSystemSettings: String { String(localized: "Open System Settings", bundle: bundle) }
    static var screenCapturePermissionReviewGuidance: String { String(
        localized: "macOS does not report whether this access has never been requested or was previously denied. Check access to continue; if needed, enable Dahlia in System Settings.",
        bundle: bundle
    ) }
    static var screenCapturePermissionDeniedGuidance: String { String(
        localized: "In System Settings, enable Dahlia under Screen & System Audio Recording. Restart Dahlia if macOS asks you to.",
        bundle: bundle
    ) }
    static var microphonePermissionDeniedGuidance: String { String(
        localized: "In System Settings, enable Dahlia under Microphone.",
        bundle: bundle
    ) }
    static var calendarPermissionDeniedGuidance: String { String(
        localized: "In System Settings, give Dahlia full access under Calendars.",
        bundle: bundle
    ) }
    static var permissionRestrictedGuidance: String { String(
        localized: "This permission is restricted by this Mac or its administrator and may not be changeable in System Settings.",
        bundle: bundle
    ) }
    static var systemSettingsOpenFailed: String { String(localized: "Could Not Open System Settings", bundle: bundle) }
    static var systemSettingsOpenFailedDescription: String { String(
        localized: "Open Privacy & Security in System Settings and choose the relevant permission manually.",
        bundle: bundle
    ) }
    static var backupDeselectAll: String { String(localized: "Deselect All Workspaces", bundle: bundle) }
    static var backupSkipWorkspace: String { String(localized: "Do Not Restore", bundle: bundle) }
    static func backupWorkspaceCount(_ count: Int) -> String {
        String(format: String(localized: "Workspaces: %d", bundle: bundle), count)
    }

    static var backupDriveRefresh: String { String(localized: "Refresh Backups", bundle: bundle) }
    static var backupLocalCopies: String { String(localized: "Local Recovery Copies", bundle: bundle) }
    static var backupDriveAmbiguousFolder: String { String(localized: "backup.storage.driveAmbiguousFolder", bundle: bundle) }
    static var backupStorageTitle: String { String(localized: "backup.storage.title", bundle: bundle) }
    static var backupStorageDestination: String { String(localized: "backup.storage.destination", bundle: bundle) }
    static var backupStorageThisMacOnly: String { String(localized: "backup.storage.thisMacOnly", bundle: bundle) }
    static var backupStorageThisMacOnlyDescription: String { String(localized: "backup.storage.thisMacOnlyDescription", bundle: bundle) }
    static var backupStorageGoogleDescription: String { String(localized: "backup.storage.googleDescription", bundle: bundle) }
    static var backupStorageDatabricksDescription: String { String(localized: "backup.storage.databricksDescription", bundle: bundle) }
    static var backupStorageUploaded: String { String(localized: "backup.storage.uploaded", bundle: bundle) }
    static var backupStorageAlreadyUploaded: String { String(localized: "backup.storage.alreadyUploaded", bundle: bundle) }
    static var backupStorageDeleted: String { String(localized: "backup.storage.deleted", bundle: bundle) }
    static var backupStorageDeleteConfirmation: String { String(localized: "backup.storage.deleteConfirmation", bundle: bundle) }
    static var backupStorageDeleteDescription: String { String(localized: "backup.storage.deleteDescription", bundle: bundle) }
    static var backupStorageDeleteGoogleDescription: String { String(localized: "backup.storage.deleteGoogleDescription", bundle: bundle) }
    static var backupStorageAuthorizationRequired: String { String(localized: "backup.storage.authorizationRequired", bundle: bundle) }
    static var backupStorageFileTooLarge: String { String(localized: "backup.storage.fileTooLarge", bundle: bundle) }
    static var backupStorageSchemaNotConfigured: String { String(localized: "backup.storage.schemaNotConfigured", bundle: bundle) }
    static var backupStorageUnsupportedUserID: String { String(localized: "backup.storage.unsupportedUserID", bundle: bundle) }
    static func backupStorageVolumeNotOwned(_ volume: String, _ owner: String) -> String {
        String(format: String(localized: "backup.storage.volumeNotOwned", bundle: bundle), volume, owner)
    }

    static func backupStorageRequestFailed(_ statusCode: Int, _ message: String) -> String {
        String(format: String(localized: "backup.storage.requestFailed", bundle: bundle), statusCode, message)
    }

    static var backupStorageInvalidResponse: String { String(localized: "backup.storage.invalidResponse", bundle: bundle) }
    static var googleDriveOAuthDisclosureTitle: String { String(localized: "Connect Google Drive for Backups", bundle: bundle) }
    static var googleDriveOAuthDisclosureOverview: String { String(localized: "google.driveDisclosure.overview", bundle: bundle) }
    static var googleDriveOAuthDisclosureAccess: String { String(localized: "google.driveDisclosure.access", bundle: bundle) }
    static var googleDriveOAuthDisclosureUseAndStorage: String { String(localized: "google.driveDisclosure.useAndStorage", bundle: bundle) }
    static var googleDriveOAuthDisclosureExternalSharing: String { String(localized: "google.driveDisclosure.externalSharing", bundle: bundle)
    }

    static var googleDriveOAuthDisclosureDeletion: String { String(localized: "google.driveDisclosure.deletion", bundle: bundle) }

    static var workspaceBackup: String { String(localized: "Workspace Backup", bundle: bundle) }
    static var backupLocalWorkspacesOnly: String { String(localized: "Only workspaces in the Local Account can be backed up.", bundle: bundle)
    }

    static var workspaceBackupDescription: String { String(
        localized: "Back up the selected workspaces together, including screenshots. Audio, external files, and account credentials are excluded.",
        bundle: bundle
    ) }
    static var backupRestoreMode: String { String(localized: "Restore Method", bundle: bundle) }
    static var backupRestoreAsNewWorkspace: String { String(localized: "Restore as a New Local Workspace", bundle: bundle) }
    static var backupOverwriteOriginalWorkspace: String { String(localized: "Overwrite the Original Local Workspace", bundle: bundle) }
    static var backupRestoreTargetUnavailable: String { String(
        localized: "Overwrite requires the original local workspace with no unprocessed recordings. Synced workspaces cannot be overwritten.",
        bundle: bundle
    ) }
    static var workspaceBackupRestoreDescription: String { String(
        localized: "Restore selected workspaces after a restart. Back up and restore each workspace independently; failed workspaces stay unchanged. Audio and external files are excluded.",
        bundle: bundle
    ) }
    static func restoredWorkspaceName(_ name: String) -> String {
        String(format: String(localized: "%@ (Restored)", bundle: bundle), name)
    }

    static var backups: String { String(localized: "Backups", bundle: bundle) }
    static var createBackup: String { String(localized: "Create Backup", bundle: bundle) }
    static var createBackupEllipsis: String { String(localized: "settings.backups.createEllipsis", bundle: bundle) }
    static var importBackup: String { String(localized: "Import Backup", bundle: bundle) }
    static var exportBackup: String { String(localized: "Export", bundle: bundle) }
    static var restoreBackup: String { String(localized: "Restore", bundle: bundle) }
    static var deleteBackup: String { String(localized: "Delete Backup", bundle: bundle) }
    static var noBackups: String { String(localized: "No Backups", bundle: bundle) }
    static var noBackupsDescription: String { String(localized: "Create a backup to preserve the selected workspace.", bundle: bundle) }
    static var backupCreated: String { String(localized: "Backup created.", bundle: bundle) }
    static var backupImported: String { String(localized: "Backup imported.", bundle: bundle) }
    static var backupExported: String { String(localized: "Backup exported.", bundle: bundle) }
    static var backupDeleted: String { String(localized: "Backup deleted.", bundle: bundle) }
    static var selectedBackupInvalid: String { String(localized: "The selected file is not a valid Dahlia backup.", bundle: bundle) }
    static var backupRestoreAlreadyPending: String { String(localized: "Another workspace restore is already pending.", bundle: bundle) }
    static var backupGenerationMissing: String { String(localized: "The selected backup generation no longer exists.", bundle: bundle) }
    static var untitledMeeting: String { String(localized: "Untitled Meeting", bundle: bundle) }

    static func resolveUnprocessedRecordings(_ count: Int) -> String {
        let format = if count == 1 {
            String(localized: "Resolve %lld unprocessed recording before continuing.", bundle: bundle)
        } else {
            String(localized: "Resolve %lld unprocessed recordings before continuing.", bundle: bundle)
        }
        return String(
            format: format,
            Int64(count)
        )
    }

    static func backupFormatUnsupported(_ version: Int) -> String {
        String(
            format: String(localized: "Backup format %lld is not supported by this version of Dahlia.", bundle: bundle),
            Int64(version)
        )
    }

    static func backupSchemaNewer(_ identifier: String) -> String {
        String(format: String(localized: "This backup uses the newer database schema %@.", bundle: bundle), identifier)
    }

    static func backupIntegrityCheckFailed(_ message: String) -> String {
        String(format: String(localized: "The backup failed its integrity check: %@", bundle: bundle), message)
    }

    static func backupWorkspaceRestored(_ name: String, sourceWorkspaceId: UUID) -> String {
        String(format: String(localized: "%@ (Source: %@): Restored.", bundle: bundle), name, String(sourceWorkspaceId.uuidString.suffix(8)))
    }

    static func backupWorkspaceRestoreFailed(_ name: String, sourceWorkspaceId: UUID, reason: String) -> String {
        String(
            format: String(localized: "%@ (Source: %@): Restore failed — %@", bundle: bundle),
            name,
            String(sourceWorkspaceId.uuidString.suffix(8)),
            reason
        )
    }

    static func backupRestoreFailed(_ reason: String) -> String {
        String(format: String(localized: "Could not restore the workspace: %@", bundle: bundle), reason)
    }

    static var invalidBackup: String { String(localized: "Invalid backup", bundle: bundle) }
    static var beforeRestoreBackup: String { String(localized: "Created before restore", bundle: bundle) }
    static var deleteBackupConfirmation: String { String(localized: "Delete this backup?", bundle: bundle) }
    static var deleteBackupDescription: String { String(
        localized: "This backup generation will be permanently deleted. This cannot be undone.",
        bundle: bundle
    ) }
    static var restoreBackupConfirmation: String { String(localized: "Restore this backup?", bundle: bundle) }
    static var unprocessedRecordings: String { String(localized: "Unprocessed Recordings", bundle: bundle) }
    static var viewUnprocessedRecordings: String { String(localized: "Open Unprocessed Recordings", bundle: bundle) }
    static var finishRecordingBeforeOpeningAnotherWorkspace: String { String(
        localized: "Finish the current recording before opening unprocessed recordings in another workspace.",
        bundle: bundle
    ) }
    static var unprocessedRecordingsDescription: String { String(
        localized: "Transcribe or discard every unprocessed recording before creating or restoring a backup.",
        bundle: bundle
    ) }
    static var noUnprocessedRecordingsDescription: String { String(
        localized: "Recordings that need manual transcription will appear here.",
        bundle: bundle
    ) }
    static var awaitingTranscription: String { String(localized: "Waiting for transcription", bundle: bundle) }
    static var transcriptionInProgress: String { String(localized: "Transcription in progress", bundle: bundle) }
    static var transcriptionFailed: String { String(localized: "Transcription failed", bundle: bundle) }
    static var recordingInProgress: String { String(localized: "Recording in progress", bundle: bundle) }
    static var transcribe: String { String(localized: "Transcribe", bundle: bundle) }
    static var discardRecording: String { String(localized: "Discard", bundle: bundle) }
    static var discardUnprocessedRecordingConfirmation: String { String(localized: "Discard this recording?", bundle: bundle) }
    static var discardUnprocessedRecordingDescription: String { String(
        localized: "The unprocessed audio and any partial transcript from this recording will be permanently deleted. The meeting remains.",
        bundle: bundle
    ) }
    static var unprocessedRecordingDiscarded: String { String(localized: "Unprocessed recording discarded.", bundle: bundle) }
    static func backupGenerationDetail(schemaVersion: Int, appVersion: String, size: String) -> String {
        String(
            format: String(localized: "Schema v%lld · Dahlia %@ · %@", bundle: bundle),
            Int64(schemaVersion),
            appVersion,
            size
        )
    }

    static var checkForUpdates: String { String(localized: "Check for Updates…", bundle: bundle) }
    static var update: String { String(localized: "Update", bundle: bundle) }
    static var updateAvailable: String { String(localized: "Update Available", bundle: bundle) }

    static func updateAvailableVersion(_ version: String) -> String {
        String(format: String(localized: "Dahlia %@ is available. Click to view the update.", bundle: bundle), version)
    }

    static var app: String { String(localized: "App", bundle: bundle) }
    static var modelProvider: String { String(localized: "Model Provider", bundle: bundle) }
    static var setupDahlia: String { String(localized: "Set Up Dahlia", bundle: bundle) }

    static func version(_ version: String) -> String {
        String(format: String(localized: "Version %@", bundle: bundle), version)
    }

    static var initialSetup: String { String(localized: "Initial Setup", bundle: bundle) }
    static var setupProgress: String { String(localized: "Setup Progress", bundle: bundle) }
    static var workingLanguages: String { String(localized: "Working Languages", bundle: bundle) }
    static var setupPreparingWorkspace: String { String(localized: "setup.preparingWorkspace", bundle: bundle) }
    static var setupWorkspaceUnavailable: String { String(localized: "setup.workspaceUnavailable", bundle: bundle) }
    static var setupComplete: String { String(localized: "Setup Complete", bundle: bundle) }
    static var piSetupDescription: String { String(localized: "setup.piDescription", bundle: bundle) }
    static var piSetupSkipDescription: String { String(localized: "setup.piSkipDescription", bundle: bundle) }
    static var continueAction: String { String(localized: "Continue", bundle: bundle) }
    static var startDahlia: String { String(localized: "Start Dahlia", bundle: bundle) }
    static var workingLanguagesSetupDescription: String { String(
        localized: "Choose the languages Dahlia should recognize. Set the AI output language in Manage Workspaces.",
        bundle: bundle
    ) }
    static var recognitionAndOCRLanguages: String { String(localized: "Recognition and OCR Languages", bundle: bundle) }
    static var modelProviderSetupDescription: String { String(localized: "setup.modelProviderDescription", bundle: bundle) }
    static var audioPermissionSetupDescription: String { String(
        localized: "Allow access to the audio sources Dahlia records. You can continue and grant access later.",
        bundle: bundle
    ) }
    static var calendarSetupTitle: String { String(localized: "Calendar (Optional)", bundle: bundle) }
    static var calendarSetupDescription: String { String(
        localized: "Connect a calendar to see upcoming meetings in Dahlia. You can set this up later.",
        bundle: bundle
    ) }
    static var setupCompletionDescription: String { String(localized: "setup.completionDescription", bundle: bundle) }
    static var setupSummary: String { String(localized: "Setup Summary", bundle: bundle) }
    static var diagnostics: String { String(localized: "Diagnostics", bundle: bundle) }
    static var notifications: String { String(localized: "Notifications", bundle: bundle) }
    static var calendar: String { String(localized: "Calendar", bundle: bundle) }
    static var meetingLinks: String { String(localized: "Meeting Links", bundle: bundle) }

    static var workspace: String { String(localized: "Workspace", bundle: bundle) }
    static var currentWorkspace: String { String(localized: "Current Workspace", bundle: bundle) }
    static var mcp: String { String(localized: "MCP", bundle: bundle) }
    static var dahliaMCP: String { String(localized: "Dahlia MCP", bundle: bundle) }
    static var copyCommand: String { String(localized: "Copy Command", bundle: bundle) }
    static var copyMeetingID: String { String(localized: "Copy meeting_id", bundle: bundle) }
    static var copyMeetingIDHint: String { String(localized: "Copies meeting_id to the clipboard", bundle: bundle) }
    static var copyRemoveCommand: String { String(localized: "Copy Remove Command", bundle: bundle) }
    static var copied: String { String(localized: "Copied", bundle: bundle) }
    static var codexCLI: String { String(localized: "Codex CLI", bundle: bundle) }
    static var claudeCode: String { String(localized: "Claude Code", bundle: bundle) }
    static var mcpPreview: String { String(localized: "Command Preview", bundle: bundle) }
    static var mcpOtherApps: String { String(localized: "mcp.otherApps", bundle: bundle) }
    static var mcpChooseApp: String { String(localized: "mcp.chooseApp", bundle: bundle) }
    static var mcpChooseScope: String { String(localized: "mcp.chooseScope", bundle: bundle) }
    static var mcpPermissions: String { String(localized: "mcp.permissions", bundle: bundle) }
    static var mcpReadOnly: String { String(localized: "mcp.readOnly", bundle: bundle) }
    static var mcpReadWrite: String { String(localized: "mcp.readWrite", bundle: bundle) }
    static var mcpWriteExplanation: String { String(localized: "mcp.writeExplanation", bundle: bundle) }
    static var mcpCommandInstructions: String { String(localized: "mcp.commandInstructions", bundle: bundle) }
    static var mcpJSONInstructions: String { String(localized: "mcp.jsonInstructions", bundle: bundle) }
    static var mcpNoWorkspaces: String { String(localized: "mcp.noWorkspaces", bundle: bundle) }
    static var mcpScopeUnavailable: String { String(localized: "mcp.scopeUnavailable", bundle: bundle) }
    static func mcpIncludedWorkspaces(_ count: Int) -> String {
        String(format: String(localized: "mcp.includedWorkspaces", bundle: bundle), count)
    }

    static var mcpAllWorkspaces: String { String(localized: "mcp.allWorkspaces", bundle: bundle) }
    static var mcpClient: String { String(localized: "Client", bundle: bundle) }
    static var mcpAllowWriteAccess: String { String(localized: "Allow Write Access", bundle: bundle) }
    static var mcpConfigurationOutput: String { String(localized: "Configuration", bundle: bundle) }
    static var copyMCPJSON: String { String(localized: "Copy mcp.json", bundle: bundle) }
    static var mcpReRegistrationHelp: String { String(localized: "Re-register Dahlia", bundle: bundle) }
    static var mcpReRegistrationHelpDescription: String { String(
        localized: "If Dahlia is already registered, run this remove command before the registration command.",
        bundle: bundle
    ) }
    static var mcpHelperUnavailable: String { String(
        localized: "The MCP helper is not available in this app build.",
        bundle: bundle
    ) }
    static var mcpFooter: String { String(localized: "mcp.scopeFooter", bundle: bundle) }
    static func registrationCommand(_ name: String) -> String {
        String(format: String(localized: "%@ registration command", bundle: bundle), name)
    }

    static var noWorkspaceSelected: String { String(localized: "No workspace selected", bundle: bundle) }
    static var dahliaAccount: String { String(localized: "Dahlia Account", bundle: bundle) }

    static var dahliaNotSignedIn: String { String(localized: "Not signed in", bundle: bundle) }
    static var dahliaWaitingForBrowser: String { String(localized: "Waiting for browser sign-in…", bundle: bundle) }
    static var dahliaSignIn: String { String(localized: "Sign In", bundle: bundle) }
    static var dahliaCloudBrowserCouldNotOpen: String { String(localized: "The sign-in page could not be opened.", bundle: bundle) }
    static var dahliaAuthorizationTimedOut: String { String(localized: "Dahlia sign-in timed out.", bundle: bundle) }
    static var dahliaUnexpectedResponse: String { String(localized: "Dahlia returned an unexpected response.", bundle: bundle) }
}
