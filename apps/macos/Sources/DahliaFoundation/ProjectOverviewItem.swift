import Foundation

/// Projects ワークスペースに表示する一覧用の集約モデル。
package struct ProjectOverviewItem: Decodable, Equatable, Identifiable, Sendable {
    package var projectId: UUID
    package var projectName: String
    package var projectDisplayName = ""
    package var parentProjectId: UUID?
    package var projectDescription = ""
    package var explicitProjectType: ProjectType?
    package var effectiveProjectType: ProjectType = .undefined
    package var typeOwnerProjectId: UUID?
    package var icon: String?
    package var color: String?
    package var revision = 1
    package var createdAt: Date
    package var meetingCount: Int
    package var latestMeetingDate: Date?

    package var id: UUID { projectId }

    package init(
        projectId: UUID,
        projectName: String,
        projectDisplayName: String = "",
        parentProjectId: UUID? = nil,
        projectDescription: String = "",
        explicitProjectType: ProjectType? = nil,
        effectiveProjectType: ProjectType = .undefined,
        typeOwnerProjectId: UUID? = nil,
        icon: String? = nil,
        color: String? = nil,
        revision: Int = 1,
        createdAt: Date,
        meetingCount: Int,
        latestMeetingDate: Date? = nil
    ) {
        self.projectId = projectId
        self.projectName = projectName
        self.projectDisplayName = projectDisplayName
        self.parentProjectId = parentProjectId
        self.projectDescription = projectDescription
        self.explicitProjectType = explicitProjectType
        self.effectiveProjectType = effectiveProjectType
        self.typeOwnerProjectId = typeOwnerProjectId
        self.icon = icon
        self.color = color
        self.revision = revision
        self.createdAt = createdAt
        self.meetingCount = meetingCount
        self.latestMeetingDate = latestMeetingDate
    }
}
