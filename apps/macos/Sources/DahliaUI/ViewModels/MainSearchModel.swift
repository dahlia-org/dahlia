import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

@MainActor
@Observable
package final class MainSearchModel {
    @ObservationIgnored let settings: AppSettings

    @ObservationIgnored let contentProvider: ScreenshotContentProvider

    package init(settings: AppSettings = AppSettings(), contentProvider: ScreenshotContentProvider = ScreenshotContentProvider()) {
        self.settings = settings
        self.contentProvider = contentProvider
    }

    package private(set) var isPresented = false
    package var inputText = ""
    package var resultKind = ""
    package private(set) var tokens: [MeetingSearchToken] = []
    package private(set) var localMeetings: [MeetingSidebarItem] = []
    package internal(set) var localScreenshots: [ScreenshotSearchResult] = []
    package internal(set) var localChats: [ChatThreadSummary] = []
    package internal(set) var hasMoreChats = false
    var isFetchingChats = false
    var lastChatSearchError: String?
    @ObservationIgnored var chatSearchTask: Task<Void, Never>?
    @ObservationIgnored var chatGeneration = 0
    var chatOffset = 0

    private var showsChats: Bool { resultKind.isEmpty || resultKind == "chat" }
    package var isLoadingChats: Bool { showsChats && isFetchingChats }
    package var chatSearchError: String? { showsChats ? lastChatSearchError : nil }

    package var chats: [ChatThreadSummary] { showsChats ? localChats : [] }

    package internal(set) var localProjects: [ProjectOverviewItem] = []
    package internal(set) var isLoading = false
    package internal(set) var errorMessage: String?
    package internal(set) var isProjectCatalogLoading = false
    package internal(set) var projectCatalogLoadFailed = false
    package private(set) var hasMoreLocalMeetings = false
    package internal(set) var hasMoreLocalScreenshots = false
    package internal(set) var isLoadingScreenshots = false
    private var hasCompletedInitialMeetingSearch = false
    package private(set) var isRecent = true
    package var selectedResultID: MainSearchResultID?

    @ObservationIgnored var meetingCursor: MeetingSearchCursor?
    @ObservationIgnored var screenshotCursor: ScreenshotSearchCursor?
    @ObservationIgnored var searchTask: Task<Void, Never>?
    @ObservationIgnored var projectSearchTask: Task<Void, Never>?
    @ObservationIgnored var screenshotSearchTask: Task<Void, Never>?
    @ObservationIgnored var generation = 0
    @ObservationIgnored var screenshotGeneration = 0
    @ObservationIgnored var projectGeneration = 0
    @ObservationIgnored var activeMeetingCriteria = MeetingSearchCriteria()
    @ObservationIgnored var activeRankingPolicy: MeetingSearchRankingPolicy?
    @ObservationIgnored private var pendingQualifierText: String?

    package var meetings: [MeetingSidebarItem] {
        resultKind.isEmpty || resultKind == "meeting" ? localMeetings : []
    }

    package var screenshots: [ScreenshotSearchResult] {
        resultKind.isEmpty || resultKind == "screenshot" ? localScreenshots : []
    }

    package var projects: [ProjectOverviewItem] {
        resultKind.isEmpty || resultKind == "project" ? localProjects : []
    }

    package var hasMoreMeetings: Bool { hasMoreLocalMeetings }
    package var hasMoreScreenshots: Bool { hasMoreLocalScreenshots }
    package var searchCoverage: String? { isRecent ? nil : L10n.textContentSearchLocal }

    package var resultIDs: [MainSearchResultID] {
        meetings.map { .meeting($0.id) }
            + presentedScreenshots.map { .screenshot($0.id) }
            + projects.map { .project($0.id) }
            + chats.map { .chat($0.id) }
    }

    package var presentedScreenshots: [ScreenshotSearchResult] {
        hasCompletedInitialMeetingSearch ? screenshots : []
    }

    package var hasResults: Bool {
        !chats.isEmpty || !meetings.isEmpty || !presentedScreenshots.isEmpty || !projects.isEmpty
    }

    package func present(using sidebarViewModel: SidebarViewModel) {
        resetSearch()
        isPresented = true
        startSearch(using: sidebarViewModel, delay: nil, appending: false)
    }

    package func dismiss() {
        isPresented = false
        resetSearch()
    }

    package func queryDidChange(using sidebarViewModel: SidebarViewModel) {
        if inputText.count > MeetingSearchQueryParser.maximumInputLength {
            inputText = String(inputText.prefix(MeetingSearchQueryParser.maximumInputLength))
            return
        }
        startSearch(using: sidebarViewModel, delay: .milliseconds(250), appending: false)
    }

    @discardableResult
    package func submit(using sidebarViewModel: SidebarViewModel) -> Bool {
        let result = MeetingSearchQueryParser.parse(
            inputText,
            existingTokens: tokens,
            projects: sidebarViewModel.flatProjects,
            tags: sidebarViewModel.allTags,
            allowsTerminalUnquotedValue: true
        )
        let didResolveQualifier = result.text != inputText || result.tokens != tokens
        guard didResolveQualifier else {
            guard let qualifier = terminalCatalogQualifier else { return false }
            if !catalogIsLoaded(for: qualifier, using: sidebarViewModel) {
                pendingQualifierText = inputText
            }
            return true
        }
        pendingQualifierText = nil
        inputText = result.text
        tokens = result.tokens
        startSearch(using: sidebarViewModel, delay: nil, appending: false)
        return true
    }

    package func removeToken(_ token: MeetingSearchToken, using sidebarViewModel: SidebarViewModel) {
        tokens.removeAll { $0.id == token.id }
        startSearch(using: sidebarViewModel, delay: nil, appending: false)
    }

    package func catalogDidChange(using sidebarViewModel: SidebarViewModel) {
        guard isPresented else { return }
        guard !resolvePendingQualifierIfPossible(using: sidebarViewModel) else { return }
        let criteria = searchCriteria(using: sidebarViewModel)
        if criteria != activeMeetingCriteria {
            startSearch(using: sidebarViewModel, delay: nil, appending: false)
        } else {
            startProjectSearch(criteria: criteria, using: sidebarViewModel)
        }
    }

    package func loadMore(using sidebarViewModel: SidebarViewModel) {
        guard hasMoreMeetings, !isLoading else { return }
        startSearch(using: sidebarViewModel, delay: nil, appending: true)
    }

    package func loadMoreScreenshots(using sidebarViewModel: SidebarViewModel) {
        guard hasMoreScreenshots, !isLoadingScreenshots else { return }
        startScreenshotSearch(
            criteria: activeMeetingCriteria,
            using: sidebarViewModel,
            appending: true
        )
    }

    package func moveSelection(by offset: Int) {
        let ids = resultIDs
        guard !ids.isEmpty else {
            selectedResultID = nil
            return
        }
        guard let selectedResultID,
              let index = ids.firstIndex(of: selectedResultID) else {
            self.selectedResultID = offset < 0 ? ids.last : ids.first
            return
        }
        self.selectedResultID = ids[min(max(index + offset, 0), ids.count - 1)]
    }

    package func resetForWorkspaceChange(using sidebarViewModel: SidebarViewModel) {
        guard isPresented else {
            resetSearch()
            return
        }
        resetSearch()
        startSearch(using: sidebarViewModel, delay: nil, appending: false)
    }

    private func resetSearch() {
        searchTask?.cancel()
        chatSearchTask?.cancel()
        chatGeneration &+= 1
        localChats = []
        hasMoreChats = false
        isFetchingChats = false
        lastChatSearchError = nil
        chatOffset = 0
        projectSearchTask?.cancel()
        screenshotSearchTask?.cancel()
        generation &+= 1
        screenshotGeneration &+= 1
        projectGeneration &+= 1
        inputText = ""
        resultKind = ""
        tokens = []
        localMeetings = []
        localScreenshots = []
        localProjects = []
        isLoading = false
        errorMessage = nil
        isProjectCatalogLoading = false
        projectCatalogLoadFailed = false
        hasMoreLocalMeetings = false
        hasMoreLocalScreenshots = false
        isLoadingScreenshots = false
        hasCompletedInitialMeetingSearch = false
        meetingCursor = nil
        screenshotCursor = nil
        activeMeetingCriteria = MeetingSearchCriteria()
        activeRankingPolicy = nil
        selectedResultID = nil
        isRecent = true
        pendingQualifierText = nil
    }

    func apply(_ page: MeetingSearchPage, appending: Bool) {
        if appending, !page.replacesResults {
            localMeetings.append(contentsOf: page.items)
        } else {
            localMeetings = page.items
        }
        meetingCursor = page.nextCursor
        hasMoreLocalMeetings = page.hasMore
        isLoading = false
        if !appending { hasCompletedInitialMeetingSearch = true }
        clearInvalidSelection()
    }

    func preparePresentation(
        criteria: MeetingSearchCriteria,
        appending: Bool
    ) {
        isRecent = criteria.isEmpty
        errorMessage = nil
        isLoading = true
        guard !appending else { return }
        localMeetings = []
        localScreenshots = []
        localProjects = []
        meetingCursor = nil
        screenshotCursor = nil
        hasMoreLocalMeetings = false
        hasMoreLocalScreenshots = false
        hasCompletedInitialMeetingSearch = false
        selectedResultID = nil
    }

    func searchCriteria(using sidebarViewModel: SidebarViewModel) -> MeetingSearchCriteria {
        let result = MeetingSearchQueryParser.parse(
            inputText,
            existingTokens: tokens,
            projects: sidebarViewModel.flatProjects,
            tags: sidebarViewModel.allTags,
            allowsTerminalUnquotedValue: false
        )
        return MeetingSearchQueryParser.criteria(text: result.text, tokens: result.tokens)
    }

    func clearInvalidSelection() {
        guard let selectedResultID, !resultIDs.contains(selectedResultID) else { return }
        self.selectedResultID = nil
    }

    private func resolvePendingQualifierIfPossible(using sidebarViewModel: SidebarViewModel) -> Bool {
        guard pendingQualifierText == inputText,
              let qualifier = terminalCatalogQualifier,
              catalogIsLoaded(for: qualifier, using: sidebarViewModel) else { return false }
        pendingQualifierText = nil
        let result = MeetingSearchQueryParser.parse(
            inputText,
            existingTokens: tokens,
            projects: sidebarViewModel.flatProjects,
            tags: sidebarViewModel.allTags,
            allowsTerminalUnquotedValue: true
        )
        guard result.text != inputText || result.tokens != tokens else { return false }
        inputText = result.text
        tokens = result.tokens
        startSearch(using: sidebarViewModel, delay: nil, appending: false)
        return true
    }

    private func catalogIsLoaded(
        for qualifier: CatalogQualifier,
        using sidebarViewModel: SidebarViewModel
    ) -> Bool {
        switch qualifier {
        case .project:
            sidebarViewModel.areSearchProjectsLoaded
        case .tag:
            sidebarViewModel.areSearchTagsLoaded
        }
    }

    private var terminalCatalogQualifier: CatalogQualifier? {
        let pattern = #"(?i)(?:^|\s)(project|tag):(?:\{[^}\n]*\}|"[^"\n]*"|[^\s]*)$"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(inputText.startIndex ..< inputText.endIndex, in: inputText)
        guard let match = expression.firstMatch(in: inputText, range: range),
              let keyRange = Range(match.range(at: 1), in: inputText) else { return nil }
        return switch inputText[keyRange].lowercased() {
        case "project": .project
        case "tag": .tag
        default: nil
        }
    }

    private enum CatalogQualifier {
        case project
        case tag
    }
}

extension MainSearchModel {
    @concurrent nonisolated static func recentProjectResults(
        from projects: [ProjectOverviewItem]
    ) async -> [ProjectOverviewItem] {
        Array(projects.sorted {
            ($0.latestMeetingDate ?? $0.createdAt) > ($1.latestMeetingDate ?? $1.createdAt)
        }.prefix(MainSearchDesign.recentResultLimit))
    }

    func toggleProject(_ project: FlatProjectRow, using sidebarViewModel: SidebarViewModel) {
        toggleToken(
            MeetingSearchToken(value: .project(id: project.id, name: project.name)),
            using: sidebarViewModel
        )
    }

    func toggleTag(_ tag: TagRecord, using sidebarViewModel: SidebarViewModel) {
        guard let id = tag.id else { return }
        toggleToken(
            MeetingSearchToken(value: .tag(id: id, name: tag.name, colorHex: tag.colorHex)),
            using: sidebarViewModel
        )
    }

    func applyRecentPeriod(_ days: Int, using sidebarViewModel: SidebarViewModel) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let startDate = calendar.date(byAdding: .day, value: -(days - 1), to: today) ?? today
        replaceDateToken(
            MeetingSearchToken(value: .dateRange(startDate: startDate, endDate: nil)),
            using: sidebarViewModel
        )
    }

    func applyDateRange(
        startDate: Date,
        endDate: Date,
        using sidebarViewModel: SidebarViewModel
    ) {
        replaceDateToken(
            MeetingSearchToken.inclusiveDateRange(startDate: startDate, endDate: endDate),
            using: sidebarViewModel
        )
    }

    func clearConditions(using sidebarViewModel: SidebarViewModel) {
        inputText = ""
        resultKind = ""
        tokens = []
        pendingQualifierText = nil
        startSearch(using: sidebarViewModel, delay: nil, appending: false)
    }

    private func toggleToken(_ token: MeetingSearchToken, using sidebarViewModel: SidebarViewModel) {
        if tokens.contains(where: { $0.id == token.id }) {
            tokens.removeAll { $0.id == token.id }
        } else {
            tokens.append(token)
        }
        startSearch(using: sidebarViewModel, delay: nil, appending: false)
    }

    private func replaceDateToken(_ token: MeetingSearchToken, using sidebarViewModel: SidebarViewModel) {
        tokens.removeAll { $0.id == MeetingSearchToken.dateRangeIdentifier }
        tokens.append(token)
        startSearch(using: sidebarViewModel, delay: nil, appending: false)
    }
}
