import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Bounded sidebar projections with their subscriptions owned by Domain.
package struct SidebarReadStore: Sendable {
    private let database: any DatabaseReader
    package init(database: any DatabaseReader) { self.database = database }

    @MainActor
    package func searchRevision() -> StoreObservation<Int> {
        StoreObservation(database: database, observation: ValueObservation.tracking { db in
            try Int.fetchOne(
                db,
                sql: "SELECT indexRevision FROM search_index_state WHERE indexKind = 'fts'"
            ) ?? 0
        }.removeDuplicates())
    }

    @MainActor
    package func workspaces() -> StoreObservation<[WorkspaceRecord]> {
        StoreObservation(database: database, observation: ValueObservation.tracking { db in
            try WorkspaceRecord.order(Column("lastOpenedAt").desc).fetchAll(db)
        })
    }

    @MainActor
    package func projects(workspaceId: UUID) -> StoreObservation<[ProjectRecord]> {
        StoreObservation(database: database, observation: ValueObservation.tracking { db in
            try ProjectRecord.fetchResolvedAll(workspaceId: workspaceId, in: db)
        })
    }

    @MainActor
    package func tags() -> StoreObservation<[TagRecord]> {
        StoreObservation(database: database, observation: ValueObservation.tracking { db in
            try TagRecord.order(Column("name").asc).fetchAll(db)
        })
    }

    @MainActor
    package func projectOverview(workspaceId: UUID) -> StoreObservation<[ProjectOverviewItem]> {
        StoreObservation(database: database, observation: ValueObservation.tracking { db in
            let projectRecords = try ProjectRecord.fetchResolvedAll(workspaceId: workspaceId, in: db)
            let aggregateRows = try Row.fetchAll(
                db,
                sql: """
                SELECT
                    projects.id AS projectId,
                    COUNT(meetings.id) AS meetingCount,
                    MAX(COALESCE(meetings.recordingStartedAt, meetings.createdAt)) AS latestMeetingDate
                FROM projects
                LEFT JOIN meetings ON meetings.projectId = projects.id
                WHERE projects.workspace_id = ?
                GROUP BY projects.id
                """,
                arguments: [workspaceId]
            )
            let aggregates = Dictionary(uniqueKeysWithValues: aggregateRows.map { row -> (UUID, (Int, Date?)) in
                let id: UUID = row["projectId"]
                let count: Int = row["meetingCount"]
                let latest: Date? = row["latestMeetingDate"]
                return (id, (count, latest))
            })
            let effectiveTypes = ProjectRecord.effectiveTypes(projectRecords)
            return projectRecords.map { project in
                let effectiveType = effectiveTypes[project.id]
                return ProjectOverviewItem(
                    projectId: project.id,
                    projectName: project.path,
                    projectDisplayName: project.name,
                    parentProjectId: project.parentProjectId,
                    projectDescription: project.description,
                    explicitProjectType: project.projectType,
                    effectiveProjectType: effectiveType?.type ?? .undefined,
                    typeOwnerProjectId: effectiveType?.ownerProjectId,
                    icon: project.icon, color: project.color,
                    revision: project.revision,
                    createdAt: project.createdAt,
                    meetingCount: aggregates[project.id]?.0 ?? 0,
                    latestMeetingDate: aggregates[project.id]?.1
                )
            }
        })
    }

    @MainActor
    package func instructions(workspaceId: UUID) -> StoreObservation<[InstructionRecord]> {
        StoreObservation(database: database, observation: ValueObservation.tracking { db in
            try InstructionRecord
                .filter(Column("workspace_id") == workspaceId)
                .order(Column("name").asc)
                .fetchAll(db)
        })
    }

    @MainActor
    package func meetingPage(workspaceId: UUID, limit: Int) -> StoreObservation<MeetingSidebarPage> {
        StoreObservation(database: database, observation: ValueObservation.tracking { db in
            try SearchQueryService.fetchMeetingSidebarPage(
                workspaceId: workspaceId,
                limit: limit,
                in: db
            )
        }.removeDuplicates())
    }

    @MainActor
    package func meetingDetail(meetingId: UUID, workspaceId: UUID) -> StoreObservation<MeetingDetailItem?> {
        StoreObservation(database: database, observation: ValueObservation.tracking { db in
            try SearchQueryService.fetchMeetingDetail(
                id: meetingId,
                workspaceId: workspaceId,
                in: db
            )
        }.removeDuplicates())
    }

    @MainActor
    package func meetingReferences(workspaceId: UUID) -> StoreObservation<[ChatMeetingReference]> {
        StoreObservation(database: database, observation: ValueObservation.tracking { db in
            try SearchQueryService.fetchMeetingReferences(workspaceId: workspaceId, in: db)
        }.removeDuplicates())
    }

    @MainActor
    package func meetingItems(ids: [UUID], workspaceId: UUID) -> StoreObservation<[MeetingSidebarItem]> {
        StoreObservation(database: database, observation: ValueObservation.tracking { db in
            try SearchQueryService.fetchMeetingSidebarItems(
                ids: ids,
                workspaceId: workspaceId,
                in: db
            )
        }.removeDuplicates())
    }

    @MainActor
    package func projectProjection(
        workspaceId: UUID,
        recentLimit: Int,
        expandedLimits: [MeetingProjectKey: Int],
        totalLimit: Int
    ) -> StoreObservation<MeetingProjectProjection> {
        StoreObservation(database: database, observation: ValueObservation.tracking { db in
            try SearchQueryService.fetchMeetingProjectProjection(
                workspaceId: workspaceId,
                recentLimit: recentLimit,
                expandedLimits: expandedLimits,
                totalLimit: totalLimit,
                in: db
            )
        }.removeDuplicates())
    }
}
