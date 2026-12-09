import Foundation

package struct AgentSkillSnapshot: Codable, Equatable, Sendable {
    package var files: [String: Data] = [:]
    package var modes: [String: Int] = [:]
    package init(files: [String: Data] = [:], modes: [String: Int] = [:]) {
        self.files = files
        self.modes = modes
    }
}
