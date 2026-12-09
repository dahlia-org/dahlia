import Foundation

public extension L10n {

    // MARK: - Workspace Picker

    static var createNewWorkspace: String { String(localized: "Create New Workspace", bundle: bundle) }
    static var addWorkspace: String { String(localized: "Add Workspace", bundle: bundle) }
    static var openFolderAsWorkspace: String { String(localized: "Open Folder as Workspace", bundle: bundle) }
    static var removeWorkspace: String { String(localized: "Delete Workspace", bundle: bundle) }
    static var currentWorkspaceRemoveDescription: String { String(
        localized: "Open a different workspace before deleting this one.",
        bundle: bundle
    ) }
    static func removeWorkspaceConfirmation(_ name: String) -> String { String(localized: "Delete workspace \(name)?", bundle: bundle) }
    static var removeWorkspaceConfirmationDescription: String { String(
        localized: """
        Dahlia will remove this workspace and its meeting history from the app. \
        Audio files managed outside the workspace folder will also be deleted. \
        Files inside the workspace folder are not changed.
        """,
        bundle: bundle
    ) }
    static var workspaceContentHandling: String { String(localized: "Workspace Content", bundle: bundle) }
    static var transferWorkspaceContent: String { String(localized: "Move content to another workspace", bundle: bundle) }
    static var deleteWorkspaceContent: String { String(localized: "Delete content permanently", bundle: bundle) }
    static var workspaceTransferDestination: String { String(localized: "Destination Workspace", bundle: bundle) }
    static var selectWorkspaceTransferDestination: String { String(localized: "Select a workspace", bundle: bundle) }
    static var transferAndDeleteWorkspace: String { String(localized: "Move Content and Delete Workspace", bundle: bundle) }
    static var noWorkspaceTransferDestination: String { String(
        localized: "No other workspace in this account. Create one before moving content.",
        bundle: bundle
    ) }
    static var workspaceTransferDescription: String { String(
        localized: "Move projects, meetings, recordings, documents and instructions within this account. Duplicate names receive a number. Account chats and workspace settings are not moved.",
        bundle: bundle
    ) }
    static var workspaceExportFilesAreKept: String { String(localized: "Existing files in the export folder stay in place.", bundle: bundle) }
    static var workspaceDetails: String { String(localized: "Workspace Details", bundle: bundle) }
    static var workspaceName: String { String(localized: "Workspace Name", bundle: bundle) }
    static var workspaceNameDescription: String { String(localized: "Enter a name for the new workspace.", bundle: bundle) }
    static func renameWorkspace(_ name: String) -> String { String(localized: "Rename \(name)", bundle: bundle) }
    static var openWorkspace: String { String(localized: "Open Workspace", bundle: bundle) }
    static var openWorkspaceDescription: String { String(localized: "Use this workspace for recordings and sync.", bundle: bundle) }
    static var selectWorkspaceDescription: String { String(localized: "Select a workspace to view its details.", bundle: bundle) }
    static var noWorkspaces: String { String(localized: "No Workspaces", bundle: bundle) }
    static var noWorkspacesDescription: String { String(
        localized: "Add a folder to start recording and syncing meetings.",
        bundle: bundle
    ) }
    static var workspaceOperationFailed: String { String(localized: "Workspace Operation Failed", bundle: bundle) }
    static var workspaceFolderSelectionFailed: String { String(localized: "Could not select the workspace folder.", bundle: bundle) }
    static var workspaceLoadFailed: String { String(localized: "Could not load workspaces.", bundle: bundle) }
    static var workspaceAddFailed: String { String(localized: "Could not add the workspace.", bundle: bundle) }
    static var workspaceRenameFailed: String { String(localized: "Could not rename the workspace.", bundle: bundle) }
    static var workspaceRemoveFailed: String { String(localized: "Could not delete the workspace.", bundle: bundle) }
    static var open: String { String(localized: "Open", bundle: bundle) }
    static var loadingLanguages: String { String(localized: "Loading supported languages...", bundle: bundle) }
    static var searchLanguages: String { String(localized: "Search languages...", bundle: bundle) }
    static var noMatchingLanguages: String { String(localized: "No matching languages", bundle: bundle) }
    static func languagesSelected(_ count: Int) -> String { String(localized: "\(count) languages selected", bundle: bundle) }
    static func additionalLanguages(_ count: Int) -> String { String(localized: "\(count) more languages", bundle: bundle) }
    static var appLanguages: String { String(localized: "App Languages", bundle: bundle) }
    static var appLanguagesDescription: String { String(
        localized: "Limits languages shown for transcription and live subtitles, automatic language detection, and screenshot text extraction.",
        bundle: bundle
    ) }
    static var recordedLanguages: String { String(localized: "Recorded Languages", bundle: bundle) }
    static var transcriptionLanguage: String { String(localized: "Transcription Language", bundle: bundle) }
    static var settingsMeetingLinksIntro: String { String(localized: "settings.meetingLinks.intro", bundle: bundle) }
    static var meetingDataProcessing: String { String(localized: "meetingDataProcessing", bundle: bundle) }
    static var meetingProcessingVideo: String { String(localized: "meetingProcessingVideo", bundle: bundle) }
    static var meetingProcessingScreenshotCapture: String { String(localized: "meetingProcessingScreenshotCapture", bundle: bundle) }
    static var meetingProcessingFlowTitle: String { String(localized: "meetingProcessingFlowTitle", bundle: bundle) }
    static var meetingProcessingFlowHint: String { String(localized: "meetingProcessingFlowHint", bundle: bundle) }
    static var meetingProcessingAudio: String { String(localized: "meetingProcessingAudio", bundle: bundle) }
    static var meetingProcessingLiveTranscription: String { String(localized: "meetingProcessingLiveTranscription", bundle: bundle) }
    static var meetingProcessingSummaryGeneration: String { String(localized: "meetingProcessingSummaryGeneration", bundle: bundle) }
    static var meetingProcessingOpenModelSettings: String { String(localized: "meetingProcessingOpenModelSettings", bundle: bundle) }
    static var meetingProcessingOpenWorkspaceSettings: String { String(localized: "meetingProcessingOpenWorkspaceSettings", bundle: bundle) }
    static var meetingProcessingImageRecognition: String { String(localized: "meetingProcessingImageRecognition", bundle: bundle) }
    static var liveTranscriptionLanguage: String { String(localized: "liveTranscriptionLanguage", bundle: bundle) }
    static var liveTranscriptionLanguageDescription: String { String(
        localized: "liveTranscriptionLanguageDescription",
        bundle: bundle
    ) }
    static var languageRange: String { String(localized: "Language Range", bundle: bundle) }
    static var allSupportedLanguages: String { String(localized: "All Supported Languages", bundle: bundle) }
    static var selectedLanguages: String { String(localized: "Selected Languages", bundle: bundle) }
}
