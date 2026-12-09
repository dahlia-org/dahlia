import Foundation

public extension L10n {

    // MARK: - Meeting Metadata

    static var addTag: String { String(localized: "Add tag", bundle: bundle) }
    static var searchOrCreateTag: String { String(localized: "Search or create tag...", bundle: bundle) }
    static var searchOrCreateProject: String { String(localized: "Search or create project...", bundle: bundle) }
    static var addInstruction: String { String(localized: "Add Instruction", bundle: bundle) }
    static var addInstructionDescription: String { String(
        localized: "Create your first instruction to customize summary output.",
        bundle: bundle
    ) }
    static var selectInstruction: String { String(localized: "Select Instruction", bundle: bundle) }
    static var selectInstructionDescription: String { String(localized: "Select an instruction to edit.", bundle: bundle) }
    static var useForSummary: String { String(localized: "Use for Summary", bundle: bundle) }
    static var useAutoInstructions: String { String(localized: "Use Auto", bundle: bundle) }
    static var summaryInstructionSelected: String { String(
        localized: "This instruction is currently used for summary generation.",
        bundle: bundle
    ) }
    static var summaryInstructionNotSelected: String { String(
        localized: "This instruction is not currently used for summary generation.",
        bundle: bundle
    ) }
    static var changesSaveAutomatically: String { String(localized: "Changes save automatically.", bundle: bundle) }
    static var instructionTitleRequired: String { String(localized: "Enter a title to save this instruction.", bundle: bundle) }
    static var deleteInstructionWarning: String { String(
        localized: "This instruction will be permanently deleted. This cannot be undone.",
        bundle: bundle
    ) }

    static func deleteInstructionConfirmation(_ name: String) -> String {
        String(format: String(localized: "Delete instruction \"%@\"?", bundle: bundle), name)
    }

    static var instructionsEmptyContent: String { String(localized: "No content yet", bundle: bundle) }
    static var noResultsFound: String { String(localized: "No results found", bundle: bundle) }
    static var noProject: String { String(localized: "No project", bundle: bundle) }
    static var invalidSummaryOutputDestination: String { String(
        localized: "The Summary output destination must resolve inside the Workspace without symlink or file path components.",
        bundle: bundle
    ) }
    static var projectDescription: String { String(localized: "Project Description", bundle: bundle) }
    static var projectDescriptionHelp: String { String(
        localized: "The description is provided as context when generating summaries. For example, you can include project members.",
        bundle: bundle
    ) }
    static var projectDescriptionPlaceholder: String { String(localized: "Describe this project...", bundle: bundle) }
    static var saving: String { String(localized: "Saving…", bundle: bundle) }
    static var saved: String { String(localized: "Saved", bundle: bundle) }
    static var deleteProject: String { String(localized: "Delete Project", bundle: bundle) }

    static func deleteProjectConfirmation(_ name: String) -> String {
        String(localized: "Delete \(name)?", bundle: bundle)
    }

    static func projectDeletionSummary(projectCount: Int, meetingCount: Int) -> String {
        String(localized: "This affects \(projectCount) projects and \(meetingCount) meetings.", bundle: bundle)
    }

    static var projectDirectoriesAreKept: String { String(
        localized: "Project directories and unrelated files will be kept.",
        bundle: bundle
    ) }
    static var deleteExportedSummaries: String {
        String(localized: "Move exported Summary files to the Trash", bundle: bundle)
    }

    static var deleteExportedSummariesHelp: String { String(
        localized: "Off by default. Project directories and unrelated files are always kept.",
        bundle: bundle
    ) }

    static func projectMeetingsWillBeDeleted(_ count: Int) -> String {
        String(
            localized: "\(count) meetings and their transcripts will be permanently deleted. This cannot be undone.",
            bundle: bundle
        )
    }

    static func projectMeetingsWillBeMoved(count: Int, destination: String) -> String {
        String(localized: "\(count) meetings will be moved to \(destination) before deletion.", bundle: bundle)
    }

    static var deletingProjects: String { String(localized: "Deleting Projects…", bundle: bundle) }

    static var meetingHandling: String { String(localized: "Meeting History", bundle: bundle) }
    static var moveMeetingsBeforeDeletingProject: String { String(
        localized: "Move meetings to another project",
        bundle: bundle
    ) }
    static var deleteMeetingsWithProject: String { String(
        localized: "Delete meetings and their transcripts",
        bundle: bundle
    ) }
    static var moveMeetingsTo: String { String(localized: "Move Meetings To", bundle: bundle) }
    static var noProjectMoveDestination: String { String(
        localized: "There are no other available projects to move meetings to.",
        bundle: bundle
    ) }
    static var moveAndDeleteProject: String { String(localized: "Move Meetings and Delete Project", bundle: bundle) }
    static var deleteProjectAndMeetings: String { String(localized: "Delete Project and Meetings", bundle: bundle) }
    static var projectOperationFailed: String { String(localized: "Could Not Update Project", bundle: bundle) }
    static var projectOperationFailedDescription: String {
        String(localized: "The project operation could not be completed.", bundle: bundle)
    }

    static var projectNotFound: String { String(localized: "The project could not be found.", bundle: bundle) }
    static var invalidProjectName: String { String(
        localized: "Enter a valid project name without '/', ':', control characters, or a leading '.' or '_'.",
        bundle: bundle
    ) }
    static var projectNameTooLong: String { String(localized: "The project name is too long.", bundle: bundle) }
    static var projectDescriptionTooLong: String {
        String(localized: "The project description must be 20,000 characters or fewer.", bundle: bundle)
    }

    static func projectAlreadyExists(_ name: String) -> String {
        String(localized: "A project named \(name) already exists in this location.", bundle: bundle)
    }

    static var subprojectTypeInheritanceError: String { String(
        localized: "Subprojects inherit their Project Type from the root Project.",
        bundle: bundle
    ) }
    static func staleProjectRevision(_ revision: Int) -> String {
        String(localized: "The Project changed before this update. Its current revision is \(revision).", bundle: bundle)
    }

    static var projectCycleError: String { String(
        localized: "A Project cannot be moved inside itself or one of its descendants.",
        bundle: bundle
    ) }
    static var projectHierarchyTooDeep: String { String(
        localized: "Projects support one level of subprojects. Choose a root Project as the parent.",
        bundle: bundle
    ) }
    static var projectWorkspaceBusy: String { String(
        localized: "Another Project operation is already running for this Workspace.",
        bundle: bundle
    ) }
    static var summaryTrashLocationUnavailable: String { String(
        localized: "The Summary output could not be moved to a recoverable Trash location.",
        bundle: bundle
    ) }
    static var invalidProjectMoveDestination: String { String(
        localized: "Choose an available project outside the hierarchy being deleted.",
        bundle: bundle
    ) }

    static func summaryFileAlreadyExists(_ name: String) -> String {
        String(localized: "A summary file named \(name) already exists in the destination.", bundle: bundle)
    }

    static func summaryFileShared(_ name: String) -> String {
        String(localized: "The summary file \(name) is linked to multiple meetings and cannot be moved safely.", bundle: bundle)
    }

    static func projectRollbackFailed(operation: String, rollback: String) -> String {
        String(
            localized: "The project operation failed (\(operation)), and Dahlia could not restore the Summary output (\(rollback)).",
            bundle: bundle
        )
    }

    static var projectManagementNoWorkspaceDescription: String { String(
        localized: "Open a workspace before managing project settings.",
        bundle: bundle
    ) }
}
