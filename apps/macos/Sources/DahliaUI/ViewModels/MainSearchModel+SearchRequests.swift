import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

extension MainSearchModel {
    func startSearch(
        using sidebarViewModel: SidebarViewModel,
        delay: Duration?,
        appending: Bool
    ) {
        searchTask?.cancel()
        generation &+= 1
        let requestGeneration = generation
        let workspaceID = sidebarViewModel.currentWorkspace?.id
        let dbQueue = sidebarViewModel.dbQueue
        let criteria = searchCriteria(using: sidebarViewModel)
        let rankingPolicy = settings.meetingSearchRankingPolicy
        let appendsCurrentRanking = appending && activeRankingPolicy == rankingPolicy
        activeMeetingCriteria = criteria
        activeRankingPolicy = rankingPolicy
        let cursor = appendsCurrentRanking ? meetingCursor : nil
        let limit = criteria.isEmpty ? MainSearchDesign.recentResultLimit : MainSearchDesign.meetingPageSize

        preparePresentation(criteria: criteria, appending: appendsCurrentRanking)
        if !appendsCurrentRanking {
            startProjectSearch(criteria: criteria, using: sidebarViewModel)
            startChatSearch(criteria: criteria, using: sidebarViewModel, appending: false, delay: delay)
            startScreenshotSearch(
                criteria: criteria,
                using: sidebarViewModel,
                appending: false,
                delay: delay
            )
        }

        guard let workspaceID, let dbQueue else {
            isLoading = false
            errorMessage = L10n.searchRequiresWorkspace
            return
        }

        searchTask = Task { [weak self] in
            do {
                if let delay {
                    try await Task.sleep(for: delay)
                }
                let page = try await SearchQueryService.searchMeetingSidebarPage(
                    workspaceId: workspaceID,
                    criteria: criteria,
                    rankingPolicy: rankingPolicy,
                    after: cursor,
                    limit: limit,
                    dbQueue: dbQueue
                )
                try Task.checkCancellation()
                guard let self,
                      self.generation == requestGeneration,
                      sidebarViewModel.currentWorkspace?.id == workspaceID else { return }
                self.apply(page, appending: appendsCurrentRanking)

            } catch is CancellationError {
                return
            } catch {
                guard let self, self.generation == requestGeneration else { return }
                self.isLoading = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    package func loadMoreChats(using sidebarViewModel: SidebarViewModel) {
        guard hasMoreChats, !isLoadingChats else { return }
        startChatSearch(criteria: activeMeetingCriteria, using: sidebarViewModel, appending: true)
    }

    private func startChatSearch(criteria: MeetingSearchCriteria, using sidebarViewModel: SidebarViewModel, appending: Bool, delay: Duration? = nil) {
        chatSearchTask?.cancel()
        isFetchingChats = false
        chatGeneration &+= 1
        let requestGeneration = chatGeneration
        if !appending {
            localChats = []
            chatOffset = 0
            hasMoreChats = false
        }
        lastChatSearchError = nil
        guard let workspace = sidebarViewModel.currentWorkspace, let dbQueue = sidebarViewModel.dbQueue else { return }
        let offset = chatOffset
        isFetchingChats = true
        chatSearchTask = Task { [weak self] in
            do {
                if let delay { try await Task.sleep(for: delay) }
                let page = try await SearchQueryService.searchChatPage(
                    accountID: AppAccount.key,
                    criteria: criteria,
                    offset: offset,
                    dbQueue: dbQueue
                )
                try Task.checkCancellation()
                guard let self, self.chatGeneration == requestGeneration,
                      sidebarViewModel.currentWorkspace?.id == workspace.id else { return }
                // A Thread that moved between pages comes back in a later offset page; list it once.
                let listed = Set(appending ? self.localChats.map(\.id) : [])
                let added = page.threads.filter { !listed.contains($0.id) }
                self.localChats = appending ? self.localChats + added : added
                self.chatOffset = offset + page.threads.count
                self.hasMoreChats = page.hasMore
                self.isFetchingChats = false
                self.clearInvalidSelection()
            } catch is CancellationError {
            } catch {
                guard let self, self.chatGeneration == requestGeneration else { return }
                self.isFetchingChats = false
                self.lastChatSearchError = error.localizedDescription
            }
        }
    }

}
