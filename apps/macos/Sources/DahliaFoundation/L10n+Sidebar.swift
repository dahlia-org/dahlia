import Foundation

public extension L10n {

    // MARK: - Sidebar

    static var createNewMeeting: String { String(localized: "Create New Meeting", bundle: bundle) }
    static var quickRecording: String { String(localized: "Quick Recording", bundle: bundle) }
    static func quickRecordingMeetingName(timestamp: String) -> String {
        String(
            format: String(localized: "Quick recording %@", bundle: bundle),
            locale: .current,
            timestamp
        )
    }

    static var meetings: String { String(localized: "Meetings", bundle: bundle) }
    static var calendarEventOptions: String { String(localized: "Event Options", bundle: bundle) }
    static var upcomingEvents: String { String(localized: "Upcoming events", bundle: bundle) }
    static var showAll: String { String(localized: "Show all", bundle: bundle) }
    static var recent: String { String(localized: "Recent", bundle: bundle) }
    static var projects: String { String(localized: "Projects", bundle: bundle) }
    static var list: String { String(localized: "List", bundle: bundle) }
    static var projectDetailDisplay: String { String(localized: "Project Detail Display", bundle: bundle) }
    static var previousMonth: String { String(localized: "Previous Month", bundle: bundle) }
    static var nextMonth: String { String(localized: "Next Month", bundle: bundle) }
    static var projectMeetingLimitReached: String { String(
        localized: "Only the newest 500 meetings are shown.",
        bundle: bundle
    ) }
    static var projectCalendarLimitReached: String { String(
        localized: "Only the newest 500 meetings in this month are shown.",
        bundle: bundle
    ) }

    static func otherMeetings(_ count: Int) -> String {
        String(format: String(localized: "%lld more", bundle: bundle), locale: .current, count)
    }

    static var pinned: String { String(localized: "Pinned", bundle: bundle) }
    static var projectOptions: String { String(localized: "Project Options", bundle: bundle) }
    static var pinProject: String { String(localized: "Pin Project", bundle: bundle) }
    static var unpinProject: String { String(localized: "Unpin Project", bundle: bundle) }
    static var editProject: String { String(localized: "Edit Project", bundle: bundle) }
    static var noMeetingsInProject: String { String(localized: "No meetings in this project", bundle: bundle) }
    static var zoomIn: String { String(localized: "Zoom In", bundle: bundle) }
    static var zoomOut: String { String(localized: "Zoom Out", bundle: bundle) }

    static var add: String { String(localized: "Add", bundle: bundle) }
    static var save: String { String(localized: "Save", bundle: bundle) }
    static var name: String { String(localized: "Name", bundle: bundle) }
    static var updated: String { String(localized: "Updated", bundle: bundle) }
    static var ascending: String { String(localized: "Ascending", bundle: bundle) }
    static var descending: String { String(localized: "Descending", bundle: bundle) }

    static var instructions: String { String(localized: "Instructions", bundle: bundle) }
    static var context: String { String(localized: "Context", bundle: bundle) }
    static var actionItems: String { String(localized: "Action Items", bundle: bundle) }
    static var me: String { String(localized: "Me", bundle: bundle) }
    static var ask: String { String(localized: "Ask", bundle: bundle) }
    static var newProject: String { String(localized: "New Project", bundle: bundle) }
    static var createProject: String { String(localized: "Create Project", bundle: bundle) }

    static var projectCreationFailedDescription: String {
        String(localized: "The project could not be created.", bundle: bundle)
    }

    static var newMeeting: String { String(localized: "New meeting", bundle: bundle) }

    static func chatMeetingDraft(_ name: String) -> String {
        String(localized: "Meeting draft: \(name)", bundle: bundle)
    }

    static func chatContextChanged(_ name: String) -> String {
        String(localized: "Context changed to \(name)", bundle: bundle)
    }

    static var chatSelectedMeetingUnavailable: String {
        String(localized: "The selected meeting is no longer available.", bundle: bundle)
    }

    static var chatSelectedProjectUnavailable: String { String(
        localized: "The selected project is no longer available.",
        bundle: bundle
    ) }

    static var projectName: String { String(localized: "Project Name", bundle: bundle) }
    static var projectColorNeutral: String { String(localized: "Neutral", bundle: bundle) }
    static var projectColorRed: String { String(localized: "Red", bundle: bundle) }
    static var projectColorOrange: String { String(localized: "Orange", bundle: bundle) }
    static var projectColorYellow: String { String(localized: "Yellow", bundle: bundle) }
    static var projectColorGreen: String { String(localized: "Green", bundle: bundle) }
    static var projectColorBlue: String { String(localized: "Blue", bundle: bundle) }
    static var projectColorPurple: String { String(localized: "Purple", bundle: bundle) }
    static var projectColorPink: String { String(localized: "Pink", bundle: bundle) }
    static var projectIconFolder: String { String(localized: "Folder", bundle: bundle) }
    static var projectIconFinance: String { String(localized: "Finance", bundle: bundle) }
    static var projectIconBook: String { String(localized: "Book", bundle: bundle) }
    static var projectIconEducation: String { String(localized: "Education", bundle: bundle) }
    static var projectIconWriting: String { String(localized: "Writing", bundle: bundle) }
    static var projectIconCode: String { String(localized: "Code", bundle: bundle) }
    static var projectIconTerminal: String { String(localized: "Terminal", bundle: bundle) }
    static var projectIconMusic: String { String(localized: "Music", bundle: bundle) }
    static var projectIconFilm: String { String(localized: "Film", bundle: bundle) }
    static var projectIconArt: String { String(localized: "Art", bundle: bundle) }
    static var projectIconHealth: String { String(localized: "Health", bundle: bundle) }
    static var projectIconPuzzle: String { String(localized: "Puzzle", bundle: bundle) }
    static var projectIconNature: String { String(localized: "Nature", bundle: bundle) }
    static var projectIconWork: String { String(localized: "Work", bundle: bundle) }
    static var projectIconAnalytics: String { String(localized: "Analytics", bundle: bundle) }
    static var projectIconAward: String { String(localized: "Award", bundle: bundle) }
    static var projectIconFitness: String { String(localized: "Fitness", bundle: bundle) }
    static var projectIconNotes: String { String(localized: "Notes", bundle: bundle) }
    static var projectIconBalance: String { String(localized: "Balance", bundle: bundle) }
    static var projectIconGlobal: String { String(localized: "Global", bundle: bundle) }
    static var projectIconTravel: String { String(localized: "Travel", bundle: bundle) }
    static var projectIconTools: String { String(localized: "Tools", bundle: bundle) }
    static var projectIconAnimals: String { String(localized: "Animals", bundle: bundle) }
    static var projectIconScience: String { String(localized: "Science", bundle: bundle) }
    static var projectIconIdeas: String { String(localized: "Ideas", bundle: bundle) }
    static var projectIconFavorite: String { String(localized: "Favorite", bundle: bundle) }
    static var parentProject: String { String(localized: "Parent Project", bundle: bundle) }
    static var workspaceRoot: String { String(localized: "Workspace Root", bundle: bundle) }
    static var projectType: String { String(localized: "Project Type", bundle: bundle) }
    static var subprojectTypeInheritanceHelp: String { String(
        localized: "This subproject inherits its Project Type from the root Project.",
        bundle: bundle
    ) }

    static func projectTypeName(_ type: ProjectType) -> String {
        switch type {
        case .customer: String(localized: "Customer", bundle: bundle)
        case .internal: String(localized: "Internal", bundle: bundle)
        case .personal: String(localized: "Personal", bundle: bundle)
        case .undefined: String(localized: "Undefined", bundle: bundle)
        }
    }

    static var location: String { String(localized: "Location", bundle: bundle) }
    static var openInObsidian: String { String(localized: "Open in Obsidian", bundle: bundle) }
    static var openInBrowser: String { String(localized: "Open in Browser", bundle: bundle) }
    static var title: String { String(localized: "Title", bundle: bundle) }
    static var all: String { String(localized: "All", bundle: bundle) }
    static var filter: String { String(localized: "Filter", bundle: bundle) }
    static var tags: String { String(localized: "Tags", bundle: bundle) }
    static var completed: String { String(localized: "Completed", bundle: bundle) }
    static var waiting: String { String(localized: "Waiting", bundle: bundle) }
    static var skipped: String { String(localized: "Skipped", bundle: bundle) }
    static var today: String { String(localized: "Today", bundle: bundle) }
    static var tomorrow: String { String(localized: "Tomorrow", bundle: bundle) }
    static var inProgress: String { String(localized: "In Progress", bundle: bundle) }
    static var noMeetingsYet: String { String(localized: "No meetings yet", bundle: bundle) }
    static var searchMeetingsAndProjects: String { String(localized: "Search meetings, screenshots, projects, and chats", bundle: bundle) }
    static var screenshotSearchResults: String { String(localized: "Screenshots", bundle: bundle) }
    static var detectedText: String { String(localized: "Detected Text", bundle: bundle) }
    static var imageDescription: String { String(localized: "Image Description", bundle: bundle) }
    static var noTextDetected: String { String(localized: "No text was detected.", bundle: bundle) }
    static var imageAnalysisFailed: String { String(localized: "Image analysis failed.", bundle: bundle) }
    static var analyzingImage: String { String(localized: "Analyzing image...", bundle: bundle) }
    static var removeSearchFilter: String { String(localized: "Remove search filter", bundle: bundle) }
    static var searchUnavailable: String { String(localized: "Search unavailable", bundle: bundle) }
    static var searchIndexRecovery: String { String(localized: "search.indexRecovery", bundle: bundle) }
    static var searchRequiresWorkspace: String { String(localized: "Select a Workspace to search.", bundle: bundle) }
    static var recentMeetings: String { String(localized: "Recent Meetings", bundle: bundle) }
    static var recentProjects: String { String(localized: "Recent Projects", bundle: bundle) }
    static var searchingMeetings: String { String(localized: "Searching…", bundle: bundle) }
    static var noMeetingsMatchSearch: String { String(localized: "No meetings match your search", bundle: bundle) }
    static var adjustMeetingSearch: String { String(
        localized: "Try changing the keywords or filters.",
        bundle: bundle
    ) }

    static var clearAllSearchConditions: String { String(localized: "Clear All", bundle: bundle) }
    static var selectedMeetingOutsideResults: String { String(localized: "Selected (Outside Results)", bundle: bundle) }
    static var period: String { String(localized: "Period", bundle: bundle) }
    static var tag: String { String(localized: "Tag", bundle: bundle) }
    static var noTagsYet: String { String(localized: "No tags yet", bundle: bundle) }
    static var loadingTags: String { String(localized: "Loading Tags…", bundle: bundle) }
    static var pastSevenDays: String { String(localized: "Past 7 days", bundle: bundle) }
    static var pastThirtyDays: String { String(localized: "Past 30 days", bundle: bundle) }
    static var customDateRange: String { String(localized: "Custom Range", bundle: bundle) }
    static var startDate: String { String(localized: "Start Date", bundle: bundle) }
    static var endDate: String { String(localized: "End Date", bundle: bundle) }
    static var invalidDateRange: String { String(localized: "Start date must be on or before the end date.", bundle: bundle) }
    static var unknownProject: String { String(localized: "Unknown Project", bundle: bundle) }
    static var unknownTag: String { String(localized: "Unknown Tag", bundle: bundle) }
    static var unknownProjectFilterHelp: String { String(
        localized: "Unknown project. Select the filter and press Delete to remove it.",
        bundle: bundle
    ) }
    static var unknownTagFilterHelp: String { String(
        localized: "Unknown tag. Select the filter and press Delete to remove it.",
        bundle: bundle
    ) }
    static var unknownProjectFilterAccessibilityLabel: String {
        String(localized: "Unknown project filter", bundle: bundle)
    }

    static var unknownTagFilterAccessibilityLabel: String {
        String(localized: "Unknown tag filter", bundle: bundle)
    }

    static var periodFilter: String { String(localized: "Period filter", bundle: bundle) }
    static var projectFilter: String { String(localized: "Project filter", bundle: bundle) }
    static var tagFilter: String { String(localized: "Tag filter", bundle: bundle) }
    static var descriptionTitle: String { String(localized: "Description", bundle: bundle) }
    static var descriptionMatch: String { String(localized: "Description:", bundle: bundle) }
    static var summaryMatch: String { String(localized: "Summary:", bundle: bundle) }
    static var calendarMatch: String { String(localized: "Event:", bundle: bundle) }
    static var tagMatch: String { String(localized: "Tag:", bundle: bundle) }
    static var projectMatch: String { String(localized: "Project:", bundle: bundle) }
    static var selectedMeeting: String { String(localized: "Selected Meeting", bundle: bundle) }
    static var loadingMeetings: String { String(localized: "Loading Meetings…", bundle: bundle) }
    static var loadingMoreMeetings: String { String(localized: "Loading More…", bundle: bundle) }
    static var retryLoadingMeetings: String { String(localized: "Retry Loading", bundle: bundle) }
    static var meetingListLoadFailed: String { String(localized: "Could Not Load Meetings", bundle: bundle) }
    static var searchForOlderMeetings: String { String(localized: "Search to find older meetings.", bundle: bundle) }
    static var refineMeetingSearch: String { String(localized: "Refine your search to find older meetings.", bundle: bundle) }

    static func projectFilterHelp(_ projectName: String) -> String {
        String(format: String(localized: "Project: %@ (includes subprojects)", bundle: bundle), projectName)
    }

    static func projectFilterAccessibilityLabel(_ projectName: String) -> String {
        String(
            format: String(localized: "Project filter, %@, includes subprojects", bundle: bundle),
            projectName
        )
    }

    static func tagFilterHelp(_ tagName: String) -> String {
        String(format: String(localized: "Tag: %@", bundle: bundle), tagName)
    }

    static func tagFilterAccessibilityLabel(_ tagName: String) -> String {
        String(format: String(localized: "Tag filter, %@", bundle: bundle), tagName)
    }

    static func periodFilterAccessibilityLabel(_ period: String) -> String {
        String(format: String(localized: "Period filter, %@", bundle: bundle), period)
    }

    static func dateRange(_ startDate: String, _ endDate: String) -> String {
        String(format: String(localized: "%@ – %@", bundle: bundle), startDate, endDate)
    }

    static func dateOnOrAfter(_ date: String) -> String {
        String(format: String(localized: "On or after %@", bundle: bundle), date)
    }

    static func dateBefore(_ date: String) -> String {
        String(format: String(localized: "Before %@", bundle: bundle), date)
    }

    static var searchProjects: String { String(localized: "Search projects...", bundle: bundle) }
    static var moveToProject: String { String(localized: "Move to Project", bundle: bundle) }
    static var noMeetingSelected: String { String(localized: "No meeting selected", bundle: bundle) }
    static var noProjectsYet: String { String(localized: "No projects yet", bundle: bundle) }
    static var noProjectsMatchFilter: String { String(localized: "No projects match the current filter.", bundle: bundle) }
    static var loadingProjects: String { String(localized: "Loading Projects…", bundle: bundle) }
    static var projectCatalogLoadFailed: String { String(localized: "Could Not Load Projects", bundle: bundle) }
    static var projectCatalogLoadFailedDescription: String { String(
        localized: "Try loading the project list again.",
        bundle: bundle
    ) }
    static var createFirstProjectDescription: String { String(
        localized: "Create a project to organize meetings and summaries.",
        bundle: bundle
    ) }
    static var clearSearch: String { String(localized: "Clear Search", bundle: bundle) }
    static var noInstructionsYet: String { String(localized: "No instructions yet", bundle: bundle) }
    static func meetingCount(_ count: Int) -> String { String(localized: "\(count) meetings", bundle: bundle) }

    static var recordingNow: String { String(localized: "Recording now", bundle: bundle) }
    static var transcribingNow: String { String(localized: "Transcribing now", bundle: bundle) }
    static var returnToRecordingMeeting: String { String(localized: "Return to recording meeting", bundle: bundle) }
    static var returnToTranscribingMeeting: String { String(localized: "Return to transcribing meeting", bundle: bundle) }
    static var yesterday: String { String(localized: "Yesterday", bundle: bundle) }
    static func deleteCount(_ count: Int) -> String { String(localized: "Delete \(count) items", bundle: bundle) }
    static func deleteMeetingConfirmation(_ name: String) -> String {
        String(format: String(localized: "Delete %@?", bundle: bundle), name)
    }

    static func deleteMeetingsConfirmation(_ count: Int) -> String {
        String(localized: "Delete \(count) meetings?", bundle: bundle)
    }

    static var deleteMeetingWarning: String { String(
        localized: "Delete this meeting and all its data permanently, including its transcript and Dahlia-managed audio. This cannot be undone.",
        bundle: bundle
    ) }

    static func deleteMeetingsWarning(_ count: Int) -> String {
        String(
            localized: "Delete \(count) meetings and all their data permanently, including transcripts and Dahlia-managed audio. This cannot be undone.",
            bundle: bundle
        )
    }

    static func selectedCount(_ count: Int) -> String { String(localized: "\(count) selected", bundle: bundle) }

    internal static func localizedCount(
        _ count: Int,
        singular: String.LocalizationValue,
        plural: String.LocalizationValue
    ) -> String {
        String(
            format: String(localized: count == 1 ? singular : plural, bundle: bundle),
            locale: .current,
            count
        )
    }
}
