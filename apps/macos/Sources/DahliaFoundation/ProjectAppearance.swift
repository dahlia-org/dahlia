import Foundation

package struct ProjectAppearance: Codable, Equatable, Sendable {
    package static let `default` = Self(icon: .folder, color: .neutral)

    package static let workspaceDefault = Self(icon: .workspace, color: .neutral)

    package var icon: ProjectIcon
    package var color: ProjectThemeColor

    package init(icon: ProjectIcon, color: ProjectThemeColor) {
        self.icon = icon
        self.color = color
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let icon = try? container.decode(ProjectIcon.self, forKey: .icon),
              let color = try? container.decode(ProjectThemeColor.self, forKey: .color) else {
            self = .default
            return
        }
        self.init(icon: icon, color: color)
    }
}
