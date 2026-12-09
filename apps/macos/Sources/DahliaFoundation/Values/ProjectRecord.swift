import Foundation

/// A stable Project entity. The canonical hierarchy is parentProjectId + name.
package struct ProjectRecord: Codable, Identifiable, Equatable, Sendable {
    package var id: UUID
    package var workspaceId: UUID
    package var parentProjectId: UUID?
    package var name: String {
        didSet {
            nameKey = DahliaProjectName.siblingKey(name)
        }
    }

    package var nameKey: String
    package var createdAt: Date
    package var description = ""
    package var projectType: ProjectType?
    package var icon: String?
    package var color: String?
    package var legacyAppearanceMigrated = false

    package var appearance: ProjectAppearance? {
        get {
            guard icon != nil || color != nil else { return nil }
            return ProjectAppearance(
                icon: icon.flatMap(ProjectIcon.init(rawValue:)) ?? .folder,
                color: color.flatMap(ProjectThemeColor.init(rawValue:)) ?? .neutral
            )
        }
        set {
            icon = newValue?.icon.rawValue
            color = newValue?.color.rawValue
        }
    }

    package var revision = 1

    /// Populated by hierarchy-aware repository reads. It is never persisted.
    package var resolvedPath: String?

    package var path: String {
        resolvedPath ?? name
    }

    package enum CodingKeys: String, CodingKey {
        case id
        case workspaceId = "workspace_id"
        case parentProjectId
        case name
        case nameKey
        case createdAt
        case description
        case projectType
        case icon, color, legacyAppearanceMigrated
        case revision
    }

    package init(
        id: UUID,
        workspaceId: UUID,
        parentProjectId: UUID?,
        name: String,
        createdAt: Date,
        description: String = "",
        projectType: ProjectType?,
        icon: String? = nil,
        color: String? = nil,
        revision: Int = 1,
        resolvedPath: String? = nil,
        appearance: ProjectAppearance? = nil
    ) {
        self.id = id
        self.workspaceId = workspaceId
        self.parentProjectId = parentProjectId
        self.name = name
        nameKey = DahliaProjectName.siblingKey(name)
        self.createdAt = createdAt
        self.description = description
        self.projectType = projectType
        self.icon = icon
        self.color = color
        self.revision = revision
        self.resolvedPath = resolvedPath
        if let appearance, parentProjectId == nil { self.appearance = appearance }
    }

    /// Compatibility initializer for call sites that construct a root or an in-memory path fixture.
    package init(
        id: UUID,
        workspaceId: UUID,
        path: String,
        createdAt: Date,
        description: String = ""
    ) {
        self.init(
            id: id,
            workspaceId: workspaceId,
            parentProjectId: nil,
            name: path.split(separator: "/").last.map(String.init) ?? path,
            createdAt: createdAt,
            description: description,
            projectType: .undefined,
            resolvedPath: path
        )
    }

    package static func resolvedPaths(_ records: [Self]) -> [UUID: String] {
        let recordsByID = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
        var paths: [UUID: String] = [:]

        func resolve(_ record: Self, visiting: Set<UUID>) -> String {
            if let path = paths[record.id] { return path }
            guard let parentProjectId = record.parentProjectId,
                  let parent = recordsByID[parentProjectId],
                  !visiting.contains(parentProjectId)
            else {
                paths[record.id] = record.name
                return record.name
            }
            let parentPath = resolve(parent, visiting: visiting.union([record.id]))
            let path = "\(parentPath)/\(record.name)"
            paths[record.id] = path
            return path
        }

        for record in records {
            _ = resolve(record, visiting: [])
        }
        return paths
    }

    package static func hierarchy(projectId: UUID, records: [Self]) -> [Self] {
        let childrenByParent = Dictionary(grouping: records, by: \.parentProjectId)
        var result: [Self] = []

        func append(_ project: Self) {
            result.append(project)
            for child in childrenByParent[project.id, default: []] {
                append(child)
            }
        }

        guard let root = records.first(where: { $0.id == projectId }) else { return [] }
        append(root)
        return result
    }

    package static func effectiveType(
        for projectId: UUID,
        records: [Self]
    ) -> (type: ProjectType, ownerProjectId: UUID)? {
        effectiveTypes(records)[projectId]
    }

    package static func effectiveTypes(
        _ records: [Self]
    ) -> [UUID: (type: ProjectType, ownerProjectId: UUID)] {
        let recordsByID = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
        var result: [UUID: (type: ProjectType, ownerProjectId: UUID)] = [:]

        func resolve(
            _ project: Self,
            visiting: Set<UUID>
        ) -> (type: ProjectType, ownerProjectId: UUID)? {
            if let effectiveType = result[project.id] { return effectiveType }
            guard !visiting.contains(project.id) else { return nil }
            let effectiveType: (type: ProjectType, ownerProjectId: UUID)? = if let parentID = project.parentProjectId,
                                                                               let parent = recordsByID[parentID] {
                resolve(parent, visiting: visiting.union([project.id]))
            } else {
                (project.projectType ?? .undefined, project.id)
            }
            result[project.id] = effectiveType
            return effectiveType
        }

        for record in records {
            _ = resolve(record, visiting: [])
        }
        return result
    }
}
