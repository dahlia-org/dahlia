import DahliaFoundation
import Foundation

/// サイドバー表示用のフラット化されたプロジェクト行。
package struct FlatProjectRow: Identifiable, Equatable {
    package let id: UUID
    package let name: String
    package let displayName: String
    package let depth: Int
    package let hasChildren: Bool

    /// ProjectRecord 配列から、入力順を保ったままサイドバー表示用のフラット行を構築する。
    package static func buildRows(fromRecords records: [ProjectRecord]) -> [Self] {
        guard !records.isEmpty else { return [] }

        let parentIDs = Set(records.compactMap(\.parentProjectId))
        var rows: [Self] = []
        rows.reserveCapacity(records.count)

        for record in records {
            let components = record.path.split(separator: "/")
            let displayName = record.name
            let depth = max(components.count - 1, 0)
            let hasChildren = parentIDs.contains(record.id)

            rows.append(
                Self(
                    id: record.id,
                    name: record.path,
                    displayName: displayName,
                    depth: depth,
                    hasChildren: hasChildren
                )
            )
        }

        return rows
    }

    package static func validParentCandidates(
        for project: ProjectRecord,
        in rows: [Self]
    ) -> [Self] {
        guard rows.first(where: { $0.id == project.id })?.hasChildren != true else {
            return []
        }
        return rows.filter { $0.id != project.id && $0.depth == 0 }
    }

    package init(id: UUID, name: String, displayName: String, depth: Int, hasChildren: Bool) {
        self.id = id
        self.name = name
        self.displayName = displayName
        self.depth = depth
        self.hasChildren = hasChildren
    }
}

/// SwiftUI の OutlineGroup に渡すプロジェクトツリー行。
package struct ProjectTreeNode: Identifiable, Equatable {
    package let project: ProjectOverviewItem
    package let displayName: String
    package let meetingCount: Int
    package let children: [Self]?

    package var id: UUID { project.projectId }

    package static func buildNodes(from projects: [ProjectOverviewItem]) -> [Self] {
        guard !projects.isEmpty else { return [] }

        var roots: [ProjectOverviewItem] = []
        var childrenByParent: [UUID: [ProjectOverviewItem]] = [:]

        for project in projects {
            guard let parentProjectId = project.parentProjectId else {
                roots.append(project)
                continue
            }

            childrenByParent[parentProjectId, default: []].append(project)
        }

        func buildNode(for project: ProjectOverviewItem) -> Self {
            let childNodes = childrenByParent[project.projectId, default: []].map(buildNode)
            let totalMeetingCount = project.meetingCount + childNodes.reduce(0) { $0 + $1.meetingCount }

            return Self(
                project: project,
                displayName: project.projectDisplayName.nilIfBlank
                    ?? project.projectName.split(separator: "/").last.map(String.init)
                    ?? project.projectName,
                meetingCount: totalMeetingCount,
                children: childNodes.isEmpty ? nil : childNodes
            )
        }

        return roots.map(buildNode)
    }

    package func filtered(matching query: String) -> Self? {
        let childNodes = children?.compactMap { $0.filtered(matching: query) } ?? []
        guard matches(query) || !childNodes.isEmpty else { return nil }

        return Self(
            project: project,
            displayName: displayName,
            meetingCount: meetingCount,
            children: childNodes.isEmpty ? nil : childNodes
        )
    }

    private func matches(_ query: String) -> Bool {
        project.projectName.localizedStandardContains(query)
            || displayName.localizedStandardContains(query)
    }

    package init(project: ProjectOverviewItem, displayName: String, meetingCount: Int, children: [Self]? = nil) {
        self.project = project
        self.displayName = displayName
        self.meetingCount = meetingCount
        self.children = children
    }
}
