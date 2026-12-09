import DahliaDomain
import Foundation
import Observation

@MainActor
@Observable
package final class ProjectDetailViewModel {
    package init() {}

    package private(set) var listItems: [MeetingSidebarItem] = []
    package private(set) var calendarItems: [MeetingSidebarItem] = []
    package private(set) var hasMoreListItems = false
    package private(set) var isListLimited = false
    package private(set) var isCalendarLimited = false
    package private(set) var isLoadingList = false
    package private(set) var isLoadingCalendar = false
    package private(set) var listError: String?
    package private(set) var calendarError: String?

    @ObservationIgnored private var projectIDs: [UUID] = []
    @ObservationIgnored private var workspaceID: UUID?
    @ObservationIgnored private var store: WorkspaceReadStore?
    @ObservationIgnored private var listLoadGeneration: UInt64 = 0
    @ObservationIgnored private var calendarLoadGeneration: UInt64 = 0

    package func reload(projectIDs: [UUID], workspaceID: UUID?, store: WorkspaceReadStore?) async {
        listLoadGeneration &+= 1
        let generation = listLoadGeneration
        self.projectIDs = projectIDs
        self.workspaceID = workspaceID
        self.store = store
        listItems = []
        hasMoreListItems = false
        isListLimited = false
        isLoadingList = false
        listError = nil
        await loadMore(generation: generation)
    }

    package func loadMore() async {
        await loadMore(generation: listLoadGeneration)
    }

    private func loadMore(generation: UInt64) async {
        guard generation == listLoadGeneration,
              !isLoadingList, !isListLimited,
              let workspaceID, let store else { return }
        let projectIDs = projectIDs
        let cursor = listItems.last.map(MeetingSidebarCursor.init)
        isLoadingList = true
        listError = nil
        defer {
            if generation == listLoadGeneration {
                isLoadingList = false
            }
        }
        do {
            let remaining = MeetingListLimits.maximumVisible - listItems.count
            guard remaining > 0 else {
                isListLimited = hasMoreListItems
                hasMoreListItems = false
                return
            }
            let page = try await Self.fetchPage(
                projectIDs: projectIDs,
                workspaceID: workspaceID,
                after: cursor,
                limit: min(MeetingListLimits.pageSize, remaining),
                store: store
            )
            guard generation == listLoadGeneration else { return }
            listItems.append(contentsOf: page.items)
            isListLimited = page.hasMore && listItems.count >= MeetingListLimits.maximumVisible
            hasMoreListItems = page.hasMore && !isListLimited
        } catch is CancellationError {
            return
        } catch {
            guard generation == listLoadGeneration else { return }
            listError = error.localizedDescription
        }
    }

    package func loadCalendar(
        containing month: Date,
        projectIDs: [UUID],
        workspaceID: UUID?,
        store: WorkspaceReadStore?,
        calendar: Calendar = .current
    ) async {
        calendarLoadGeneration &+= 1
        let generation = calendarLoadGeneration
        calendarItems = []
        isCalendarLimited = false
        isLoadingCalendar = false
        calendarError = nil
        guard let interval = ProjectCalendarMonth.interval(containing: month, calendar: calendar),
              let workspaceID, let store else { return }
        isLoadingCalendar = true
        defer {
            if generation == calendarLoadGeneration {
                isLoadingCalendar = false
            }
        }
        do {
            let page = try await Self.fetchPage(
                projectIDs: projectIDs,
                workspaceID: workspaceID,
                dateInterval: interval,
                limit: MeetingListLimits.maximumVisible,
                store: store
            )
            guard generation == calendarLoadGeneration else { return }
            calendarItems = page.items
            isCalendarLimited = page.hasMore
        } catch is CancellationError {
            return
        } catch {
            guard generation == calendarLoadGeneration else { return }
            calendarError = error.localizedDescription
        }
    }

    private nonisolated static func fetchPage(
        projectIDs: [UUID],
        workspaceID: UUID,
        dateInterval: DateInterval? = nil,
        after cursor: MeetingSidebarCursor? = nil,
        limit: Int,
        store: WorkspaceReadStore
    ) async throws -> MeetingSidebarPage {
        // The pool reads off MainActor without waiting for writes, and cancelling interrupts the statement.
        let page = try await store.projectHierarchyMeetingPage(
            projectIDs: projectIDs, workspaceID: workspaceID, dateInterval: dateInterval, after: cursor, limit: limit
        )
        try Task.checkCancellation()
        return page
    }
}
