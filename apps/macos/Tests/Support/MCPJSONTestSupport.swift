import Foundation
@testable import DahliaMCPServerLib

extension DahliaMCPServer {
    /// Domain fixtures use Foundation JSON; production dispatch uses Codable JSON end to end.
    func executeTestTool(named name: String, arguments: [String: Any]) throws -> [String: Any] {
        let typed = try arguments.mapValues { try MCPValue(foundation: $0) }
        return try executeTool(named: name, arguments: typed).mapValues { try $0.foundationValue() }
    }
}
