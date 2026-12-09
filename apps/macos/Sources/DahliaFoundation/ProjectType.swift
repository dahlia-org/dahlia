import Foundation

public enum ProjectType: String, CaseIterable, Codable, Sendable {
    case customer
    case `internal`
    case personal
    case undefined
}
