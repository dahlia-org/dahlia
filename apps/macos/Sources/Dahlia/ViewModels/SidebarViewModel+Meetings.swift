import Foundation
import GRDB

extension SidebarViewModel {
    func meetingDescription(id meetingId: UUID, workspaceId: UUID) async -> String? {
        guard let dbQueue,
              currentWorkspace?.id == workspaceId else { return nil }
        return await (try? dbQueue.read { db in
            try MeetingRepository.fetchMeetingDescription(
                id: meetingId,
                workspaceId: workspaceId,
                in: db
            )
        })
    }

    func meetingHoverCardContent(id meetingId: UUID) async -> (
        item: MeetingSidebarItem, description: String, projectAppearance: ProjectAppearance?
    )? {
        guard let dbQueue else { return nil }
        return await (try? dbQueue.read { db in
            guard let workspaceId = try MeetingRecord.fetchOne(db, key: meetingId)?.workspaceId,
                  let item = try MeetingRepository.fetchMeetingSidebarItems(
                      ids: [meetingId],
                      workspaceId: workspaceId,
                      in: db
                  ).first else { return nil }
            let description = try MeetingRepository.fetchMeetingDescription(
                id: meetingId,
                workspaceId: workspaceId,
                in: db
            )
            var project = try item.projectId.flatMap { try ProjectRecord.fetchOne(db, key: $0) }
            if let parentID = project?.parentProjectId {
                project = try ProjectRecord.fetchOne(db, key: parentID)
            }
            return (item: item, description: description ?? "", projectAppearance: project?.appearance)
        })
    }

    func containsMeeting(id meetingId: UUID) async -> Bool {
        guard let dbQueue,
              let workspaceId = currentWorkspace?.id else { return false }
        return await (try? dbQueue.read { db in
            try MeetingRecord.fetchOne(db, key: meetingId)?.workspaceId == workspaceId
        }) == true && currentWorkspace?.id == workspaceId
    }

    var meetingSearchQuery: String {
        meetingSearchCriteria.text
    }

    var isSearchingMeetings: Bool {
        !meetingSearchCriteria.isEmpty
    }

    var displayedMeetingItems: [MeetingSidebarItem] {
        isSearchingMeetings ? meetingSearchItems : meetingSidebarItems
    }

    var displayedMeetingGroups: [MeetingDateGroup] {
        isSearchingMeetings ? meetingSearchGroups : meetingSidebarGroups
    }

    var isDisplayedMeetingListLoaded: Bool {
        isSearchingMeetings ? isMeetingSearchLoaded : isMeetingListLoaded
    }

    var isDisplayedMeetingListLoadingMore: Bool {
        isSearchingMeetings ? isMeetingSearchLoadingMore : isMeetingListLoadingMore
    }

    var displayedMeetingListLoadError: String? {
        isSearchingMeetings ? meetingSearchLoadError : meetingListLoadError
    }

    var hasMoreDisplayedMeetings: Bool {
        isSearchingMeetings ? hasMoreMeetingSearchResults : hasMoreMeetings
    }

    var isDisplayedMeetingListLimited: Bool {
        isSearchingMeetings ? isMeetingSearchLimited : isMeetingListLimited
    }

    func startMeetingListObservation(dbQueue: any DatabaseWriter, workspaceId: UUID) {
        meetingListObservation?.cancel()
        meetingListObservationGeneration &+= 1
        let generation = meetingListObservationGeneration
        let observation = ValueObservation.tracking { db in
            try MeetingRepository.fetchMeetingSidebarPage(
                workspaceId: workspaceId,
                limit: Self.meetingPageSize,
                in: db
            )
        }
        .removeDuplicates()
        meetingListObservation = observation.start(
            in: dbQueue,
            onError: { [weak self] error in
                sidebarViewModelLogger.error("Failed to load meeting sidebar \(AppLogger.fields(error))")
                ErrorReportingService.capture(error, context: ["source": "meetingSidebarObservation"])
                guard let self,
                      self.currentWorkspace?.id == workspaceId,
                      self.meetingListObservationGeneration == generation else { return }
                self.isMeetingListLoaded = true
                self.isMeetingListLoadingMore = false
                self.meetingListLoadError = error.localizedDescription
            },
            onChange: { [weak self] page in
                guard let self,
                      self.currentWorkspace?.id == workspaceId,
                      self.meetingListObservationGeneration == generation else { return }
                self.applyInitialMeetingPage(page)
            }
        )
    }

    func restartMeetingSearchIfNeeded(dbQueue: any DatabaseWriter, workspaceId: UUID) {
        guard !meetingSearchCriteria.isEmpty else { return }
        startMeetingSearch(
            dbQueue: dbQueue,
            workspaceId: workspaceId,
            criteria: meetingSearchCriteria,
            delay: nil,
            appending: false
        )
    }

    private func startMeetingSearch(
        dbQueue: any DatabaseWriter,
        workspaceId: UUID,
        criteria: MeetingSearchCriteria,
        delay: Duration?,
        appending: Bool
    ) {
        meetingSearchTask?.cancel()
        meetingSearchObservationGeneration &+= 1
        let generation = meetingSearchObservationGeneration
        let searchQueue = dbQueue
        let rankingPolicy = AppSettings.shared.meetingSearchRankingPolicy
        let appendsCurrentRanking = appending && activeMeetingSearchRankingPolicy == rankingPolicy
        activeMeetingSearchRankingPolicy = rankingPolicy
        let cursor = appendsCurrentRanking ? meetingSearchCursor : nil
        meetingSearchTask = Task { [weak self] in
            do {
                if let delay {
                    try await Task.sleep(for: delay)
                }
                let page = try await MeetingRepository.searchMeetingSidebarPage(
                    workspaceId: workspaceId,
                    criteria: criteria,
                    rankingPolicy: rankingPolicy,
                    after: cursor,
                    limit: Self.meetingPageSize,
                    dbQueue: searchQueue
                )
                try Task.checkCancellation()
                guard let self,
                      self.currentWorkspace?.id == workspaceId,
                      self.meetingSearchCriteria == criteria,
                      self.meetingSearchObservationGeneration == generation else { return }

                if appendsCurrentRanking, !page.replacesResults {
                    self.appendMeetingSearchPage(page)
                } else {
                    self.meetingSearchItems = page.items
                    self.meetingSearchGroups = page.groups
                    self.meetingSearchCursor = page.nextCursor
                    self.updateMeetingSearchBoundary(hasMore: page.hasMore)
                    self.isMeetingSearchLoaded = true
                    self.isMeetingSearchLoadingMore = false
                    self.meetingSearchLoadError = nil
                }
            } catch is CancellationError {
                return
            } catch {
                sidebarViewModelLogger.error("Failed to search meetings \(AppLogger.fields(error))")
                ErrorReportingService.capture(error, context: ["source": "meetingSidebarSearch"])
                guard let self,
                      self.currentWorkspace?.id == workspaceId,
                      self.meetingSearchCriteria == criteria,
                      self.meetingSearchObservationGeneration == generation else { return }
                self.isMeetingSearchLoaded = true
                self.isMeetingSearchLoadingMore = false
                self.meetingSearchLoadError = error.localizedDescription
            }
        }
    }

    func startSelectedMeetingObservationIfNeeded() {
        selectedMeetingObservation?.cancel()
        selectedMeetingObservationGeneration &+= 1
        selectedMeetingDetail = nil
        selectedMeetingDetailLoadError = nil
        guard let meetingId = selectedMeetingId,
              let dbQueue,
              let workspaceId = currentWorkspace?.id else { return }

        let generation = selectedMeetingObservationGeneration
        let observation = ValueObservation.tracking { db in
            try MeetingRepository.fetchMeetingDetail(
                id: meetingId,
                workspaceId: workspaceId,
                in: db
            )
        }
        .removeDuplicates()
        selectedMeetingObservation = observation.start(
            in: dbQueue,
            onError: { [weak self] error in
                sidebarViewModelLogger.error("Failed to load selected meeting \(AppLogger.fields(error))")
                ErrorReportingService.capture(error, context: ["source": "selectedMeetingObservation"])
                guard let self,
                      self.currentWorkspace?.id == workspaceId,
                      self.selectedMeetingId == meetingId,
                      self.selectedMeetingObservationGeneration == generation else { return }
                self.selectedMeetingDetailLoadError = error.localizedDescription
                self.lastError = error.localizedDescription
            },
            onChange: { [weak self] detail in
                guard let self,
                      self.currentWorkspace?.id == workspaceId,
                      self.selectedMeetingId == meetingId,
                      self.selectedMeetingObservationGeneration == generation else { return }
                guard let detail else {
                    self.selectedMeetingIds.remove(meetingId)
                    return
                }
                self.selectedMeetingDetailLoadError = nil
                self.selectedMeetingDetail = detail
            }
        )
    }

    func startMeetingReferencesObservation(dbQueue: any DatabaseWriter, workspaceId: UUID) {
        meetingReferencesObservation?.cancel()
        meetingReferencesObservationGeneration &+= 1
        let generation = meetingReferencesObservationGeneration
        let observation = ValueObservation.tracking { db in
            try MeetingRepository.fetchMeetingReferences(workspaceId: workspaceId, in: db)
        }
        .removeDuplicates()
        meetingReferencesObservation = observation.start(
            in: dbQueue,
            onError: { [weak self] error in
                sidebarViewModelLogger.error("Failed to load meeting references \(AppLogger.fields(error))")
                ErrorReportingService.capture(error, context: ["source": "meetingReferenceObservation"])
                guard let self,
                      self.currentWorkspace?.id == workspaceId,
                      self.meetingReferencesObservationGeneration == generation else { return }
                self.isMeetingCatalogLoaded = false
            },
            onChange: { [weak self] references in
                guard let self,
                      self.currentWorkspace?.id == workspaceId,
                      self.meetingReferencesObservationGeneration == generation else { return }
                let removedIds = Set(self.meetingReferences.map(\.id))
                    .subtracting(references.map(\.id))
                self.meetingReferences = references
                self.isMeetingCatalogLoaded = true
                if !removedIds.isEmpty {
                    self.selectedMeetingIds.subtract(removedIds)
                }
            }
        )
    }

    func loadMeetingReferencesIfNeeded() {
        guard !isMeetingCatalogRequested,
              let dbQueue,
              let workspaceId = currentWorkspace?.id else { return }
        isMeetingCatalogRequested = true
        startMeetingReferencesObservation(dbQueue: dbQueue, workspaceId: workspaceId)
    }

    func resetMeetingListPagination() {
        meetingPageLoadTask?.cancel()
        meetingPageLoadGeneration &+= 1
        additionalMeetingRowsObservation?.cancel()
        additionalMeetingRowsObservationGeneration &+= 1
        meetingSidebarItems.removeAll()
        meetingSidebarGroups.removeAll()
        meetingInitialPageIDs.removeAll()
        meetingListCursor = nil
        hasMoreMeetings = false
        isMeetingListLimited = false
        isMeetingListLoaded = false
        isMeetingListLoadingMore = false
        meetingListLoadError = nil
    }

    func updateCachedMeetingName(id: UUID, name: String) {
        updateCachedMeetingItems(id: id) { item in
            item.meetingName = name
        }
        restartCurrentMeetingSearch()
    }

    func updateCachedMeetingProject(id: UUID, projectId: UUID?, projectName: String?) {
        updateCachedMeetingItems(id: id) { item in
            item.projectId = projectId
            item.projectName = projectName
        }
    }

    func removeCachedMeetings(ids: Set<UUID>) {
        meetingSidebarItems.removeAll { ids.contains($0.id) }
        meetingSearchItems.removeAll { ids.contains($0.id) }
        meetingSidebarGroups = MeetingDateGrouping.groups(from: meetingSidebarItems)
        refreshMeetingSearchGroups()
        startAdditionalMeetingRowsObservationIfNeeded()
    }

    func restartCurrentMeetingSearch() {
        guard let dbQueue,
              let workspaceId = currentWorkspace?.id else { return }
        restartMeetingSearchIfNeeded(dbQueue: dbQueue, workspaceId: workspaceId)
    }

    func updateMeetingSearchQuery(_ value: String) {
        updateMeetingSearchCriteria(MeetingSearchCriteria(text: value))
    }

    func updateMeetingSearchCriteria(_ criteria: MeetingSearchCriteria) {
        guard criteria != meetingSearchCriteria else { return }

        meetingSearchTask?.cancel()
        meetingSearchObservationGeneration &+= 1
        meetingSearchCriteria = criteria
        meetingSearchItems.removeAll()
        meetingSearchGroups.removeAll()
        meetingSearchLoadError = nil
        hasMoreMeetingSearchResults = false
        meetingSearchCursor = nil
        activeMeetingSearchRankingPolicy = nil
        isMeetingSearchLimited = false

        guard !criteria.isEmpty else {
            isMeetingSearchLoaded = true
            isMeetingSearchLoadingMore = false
            return
        }

        isMeetingSearchLoaded = false
        isMeetingSearchLoadingMore = false
        guard let dbQueue,
              let workspaceId = currentWorkspace?.id else { return }
        startMeetingSearch(
            dbQueue: dbQueue,
            workspaceId: workspaceId,
            criteria: criteria,
            delay: .milliseconds(250),
            appending: false
        )
    }

    func loadMoreDisplayedMeetings() {
        guard hasMoreDisplayedMeetings,
              !isDisplayedMeetingListLoadingMore,
              displayedMeetingListLoadError == nil,
              let dbQueue,
              let workspaceId = currentWorkspace?.id else { return }

        if isSearchingMeetings {
            isMeetingSearchLoadingMore = true
            startMeetingSearch(
                dbQueue: dbQueue,
                workspaceId: workspaceId,
                criteria: meetingSearchCriteria,
                delay: nil,
                appending: true
            )
        } else {
            isMeetingListLoadingMore = true
            loadNextMeetingPage(dbQueue: dbQueue, workspaceId: workspaceId)
        }
    }

    func retryDisplayedMeetingLoading() {
        guard let dbQueue,
              let workspaceId = currentWorkspace?.id else { return }

        if isSearchingMeetings {
            let hasItems = !meetingSearchItems.isEmpty
            meetingSearchLoadError = nil
            if hasItems {
                isMeetingSearchLoadingMore = true
            } else {
                isMeetingSearchLoaded = false
            }
            startMeetingSearch(
                dbQueue: dbQueue,
                workspaceId: workspaceId,
                criteria: meetingSearchCriteria,
                delay: nil,
                appending: hasItems
            )
        } else {
            let hasItems = !meetingSidebarItems.isEmpty
            meetingListLoadError = nil
            if hasItems {
                isMeetingListLoadingMore = true
            } else {
                isMeetingListLoaded = false
            }
            if hasItems {
                loadNextMeetingPage(dbQueue: dbQueue, workspaceId: workspaceId)
            } else {
                startMeetingListObservation(dbQueue: dbQueue, workspaceId: workspaceId)
            }
        }
    }

    private func applyInitialMeetingPage(_ page: MeetingSidebarPage) {
        let pageIDs = page.items.map(\.id)
        let hasStableBoundary = !meetingInitialPageIDs.isEmpty && pageIDs == meetingInitialPageIDs

        if hasStableBoundary, meetingSidebarItems.count >= meetingInitialPageIDs.count {
            meetingSidebarItems.replaceSubrange(
                0 ..< meetingInitialPageIDs.count,
                with: page.items
            )
        } else {
            meetingPageLoadTask?.cancel()
            meetingPageLoadGeneration &+= 1
            meetingSidebarItems = page.items
            meetingListCursor = page.nextCursor
            isMeetingListLimited = false
        }

        meetingInitialPageIDs = pageIDs
        meetingSidebarGroups = MeetingDateGrouping.groups(from: meetingSidebarItems)
        if !hasStableBoundary || meetingSidebarItems.count == page.items.count {
            updateMeetingListBoundary(hasMore: page.hasMore)
        }
        isMeetingListLoaded = true
        isMeetingListLoadingMore = false
        meetingListLoadError = nil
        startAdditionalMeetingRowsObservationIfNeeded()
    }

    private func loadNextMeetingPage(dbQueue: any DatabaseWriter, workspaceId: UUID) {
        guard let cursor = meetingListCursor else {
            isMeetingListLoadingMore = false
            hasMoreMeetings = false
            return
        }

        meetingPageLoadTask?.cancel()
        meetingPageLoadGeneration &+= 1
        let generation = meetingPageLoadGeneration
        meetingPageLoadTask = Task { [weak self] in
            do {
                // The pool reads off MainActor without waiting for writes, and cancelling interrupts the statement.
                let page = try await dbQueue.read { db in
                    try MeetingRepository.fetchMeetingSidebarPage(
                        workspaceId: workspaceId,
                        after: cursor,
                        limit: Self.meetingPageSize,
                        in: db
                    )
                }
                try Task.checkCancellation()
                guard let self,
                      self.currentWorkspace?.id == workspaceId,
                      self.meetingPageLoadGeneration == generation,
                      self.meetingListCursor == cursor else { return }
                self.meetingSidebarItems.append(contentsOf: page.items)
                self.meetingSidebarGroups = MeetingDateGrouping.groups(from: self.meetingSidebarItems)
                self.meetingListCursor = page.nextCursor
                self.updateMeetingListBoundary(hasMore: page.hasMore)
                self.isMeetingListLoadingMore = false
                self.meetingListLoadError = nil
                self.startAdditionalMeetingRowsObservationIfNeeded()
            } catch is CancellationError {
                return
            } catch {
                sidebarViewModelLogger.error("Failed to load more meetings \(AppLogger.fields(error))")
                ErrorReportingService.capture(error, context: ["source": "meetingSidebarPage"])
                guard let self,
                      self.currentWorkspace?.id == workspaceId,
                      self.meetingPageLoadGeneration == generation else { return }
                self.isMeetingListLoadingMore = false
                self.meetingListLoadError = error.localizedDescription
            }
        }
    }

    private func appendMeetingSearchPage(_ page: MeetingSearchPage) {
        meetingSearchItems.append(contentsOf: page.items)
        refreshMeetingSearchGroups()
        meetingSearchCursor = page.nextCursor
        updateMeetingSearchBoundary(hasMore: page.hasMore)
        isMeetingSearchLoaded = true
        isMeetingSearchLoadingMore = false
        meetingSearchLoadError = nil
    }

    private func startAdditionalMeetingRowsObservationIfNeeded() {
        additionalMeetingRowsObservation?.cancel()
        additionalMeetingRowsObservationGeneration &+= 1

        let ids = Array(meetingSidebarItems.dropFirst(meetingInitialPageIDs.count).map(\.id))
        guard !ids.isEmpty,
              let dbQueue,
              let workspaceId = currentWorkspace?.id else { return }

        let generation = additionalMeetingRowsObservationGeneration
        let observedIDs = Set(ids)
        let observation = ValueObservation.tracking { db in
            try MeetingRepository.fetchMeetingSidebarItems(
                ids: ids,
                workspaceId: workspaceId,
                in: db
            )
        }
        .removeDuplicates()
        additionalMeetingRowsObservation = observation.start(
            in: dbQueue,
            onError: { error in
                sidebarViewModelLogger.error(
                    "Failed to refresh additional meeting rows \(AppLogger.fields(error))"
                )
                ErrorReportingService.capture(
                    error,
                    context: ["source": "additionalMeetingRowsObservation"]
                )
            },
            onChange: { [weak self] items in
                guard let self,
                      self.currentWorkspace?.id == workspaceId,
                      self.additionalMeetingRowsObservationGeneration == generation else { return }

                let itemsByID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
                self.meetingSidebarItems.removeAll {
                    observedIDs.contains($0.id) && itemsByID[$0.id] == nil
                }
                for index in self.meetingSidebarItems.indices {
                    guard let item = itemsByID[self.meetingSidebarItems[index].id] else { continue }
                    self.meetingSidebarItems[index] = item
                }
                self.meetingSidebarGroups = MeetingDateGrouping.groups(from: self.meetingSidebarItems)
            }
        )
    }

    private func updateMeetingListBoundary(hasMore: Bool) {
        isMeetingListLimited = hasMore && meetingSidebarItems.count >= Self.maximumVisibleMeetings
        hasMoreMeetings = hasMore && !isMeetingListLimited
    }

    private func updateMeetingSearchBoundary(hasMore: Bool) {
        isMeetingSearchLimited = hasMore && meetingSearchItems.count >= Self.maximumVisibleMeetings
        hasMoreMeetingSearchResults = hasMore && !isMeetingSearchLimited
    }

    private func updateCachedMeetingItems(
        id: UUID,
        update: (inout MeetingSidebarItem) -> Void
    ) {
        if let index = meetingSidebarItems.firstIndex(where: { $0.id == id }) {
            update(&meetingSidebarItems[index])
            meetingSidebarGroups = MeetingDateGrouping.groups(from: meetingSidebarItems)
        }
        if let index = meetingSearchItems.firstIndex(where: { $0.id == id }) {
            update(&meetingSearchItems[index])
            refreshMeetingSearchGroups()
        }
    }

    private func refreshMeetingSearchGroups() {
        if meetingSearchCriteria.text.isEmpty {
            meetingSearchGroups = MeetingDateGrouping.groups(from: meetingSearchItems)
        } else {
            meetingSearchGroups = MeetingDateGrouping.searchResultGroups(from: meetingSearchItems)
        }
    }

    func meetingSidebarItem(id: UUID) -> MeetingSidebarItem? {
        if let item = meetingSidebarItems.first(where: { $0.meetingId == id }) {
            return item
        }
        if let item = meetingSearchItems.first(where: { $0.meetingId == id }) {
            return item
        }
        guard let selectedMeetingDetail,
              selectedMeetingDetail.meetingId == id else { return nil }
        return MeetingSidebarItem(detail: selectedMeetingDetail)
    }

    var selectedMeetingOutsideDisplayedItems: MeetingSidebarItem? {
        guard let selectedMeetingId,
              !displayedMeetingItems.contains(where: { $0.meetingId == selectedMeetingId }),
              let selectedMeetingDetail else { return nil }
        return MeetingSidebarItem(detail: selectedMeetingDetail)
    }
}
