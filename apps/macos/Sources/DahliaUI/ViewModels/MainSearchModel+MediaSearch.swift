import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

extension MainSearchModel {
    func startScreenshotSearch(
        criteria: MeetingSearchCriteria,
        using sidebarViewModel: SidebarViewModel,
        appending: Bool,
        delay: Duration? = nil
    ) {
        screenshotSearchTask?.cancel()
        screenshotGeneration &+= 1
        let requestGeneration = screenshotGeneration
        guard !criteria.text.isEmpty,
              let workspaceID = sidebarViewModel.currentWorkspace?.id,
              let dbQueue = sidebarViewModel.dbQueue else {
            if !appending { localScreenshots = [] }
            hasMoreLocalScreenshots = false
            isLoadingScreenshots = false
            return
        }
        let cursor = appending ? screenshotCursor : nil
        isLoadingScreenshots = true
        screenshotSearchTask = Task { [weak self] in
            do {
                if let delay {
                    try await Task.sleep(for: delay)
                }
                let page = try await SearchQueryService.searchScreenshotPage(
                    workspaceID: workspaceID,
                    criteria: criteria,
                    after: cursor,
                    limit: MainSearchDesign.screenshotPageSize,
                    dbQueue: dbQueue
                )
                try Task.checkCancellation()
                guard let self,
                      self.screenshotGeneration == requestGeneration,
                      sidebarViewModel.currentWorkspace?.id == workspaceID else { return }
                if appending, !page.replacesResults {
                    self.localScreenshots.append(contentsOf: page.items)
                } else {
                    self.localScreenshots = page.items
                }
                self.screenshotCursor = page.nextCursor
                self.hasMoreLocalScreenshots = page.nextCursor != nil
                self.isLoadingScreenshots = false
                self.clearInvalidSelection()
            } catch is CancellationError {
            } catch {
                guard let self, self.screenshotGeneration == requestGeneration else { return }
                self.isLoadingScreenshots = false
            }
        }
    }

    package func screenshotIsAvailable(id: UUID, contentHash: String, using sidebarViewModel: SidebarViewModel) async -> Bool {
        guard let workspaceID = sidebarViewModel.currentWorkspace?.id,
              let dbQueue = sidebarViewModel.dbQueue else { return false }
        return await (try? contentProvider.isAvailable(
            id: id, workspaceID: workspaceID, contentHash: contentHash, dbQueue: dbQueue
        )) == true
    }

    package func screenshotImageData(id: UUID, using sidebarViewModel: SidebarViewModel) async -> Data? {
        guard let workspaceID = sidebarViewModel.currentWorkspace?.id,
              let dbQueue = sidebarViewModel.dbQueue else { return nil }
        return try? await MeetingRepository.screenshotImageData(id: id, workspaceID: workspaceID, dbQueue: dbQueue, contentProvider: contentProvider)
    }

    func startProjectSearch(
        criteria: MeetingSearchCriteria,
        using sidebarViewModel: SidebarViewModel
    ) {
        projectSearchTask?.cancel()
        projectGeneration &+= 1
        let requestGeneration = projectGeneration

        localProjects = []
        clearInvalidSelection()
        isProjectCatalogLoading = false
        projectCatalogLoadFailed = sidebarViewModel.projectCatalogLoadFailed
        guard let workspaceID = sidebarViewModel.currentWorkspace?.id,
              let dbQueue = sidebarViewModel.dbQueue else { return }
        guard !projectCatalogLoadFailed else { return }
        guard sidebarViewModel.isProjectCatalogLoaded else {
            isProjectCatalogLoading = true
            return
        }

        isProjectCatalogLoading = true
        let projectItems = sidebarViewModel.allProjectItems
        projectSearchTask = Task { [weak self] in
            let results: [ProjectOverviewItem]
            if criteria.isEmpty {
                results = await Self.recentProjectResults(from: projectItems)
            } else if criteria.text.isEmpty {
                results = []
            } else {
                do {
                    let ids = try await SearchQueryService.searchProjectIDs(
                        workspaceID: workspaceID,
                        query: criteria.text,
                        limit: MainSearchDesign.projectResultLimit,
                        dbQueue: dbQueue
                    )
                    let byID = Dictionary(uniqueKeysWithValues: projectItems.map { ($0.id, $0) })
                    results = ids.compactMap { byID[$0] }
                } catch {
                    results = []
                }
            }
            guard let self, self.projectGeneration == requestGeneration else { return }
            self.localProjects = results
            self.isProjectCatalogLoading = false
            self.clearInvalidSelection()
        }
    }

}
