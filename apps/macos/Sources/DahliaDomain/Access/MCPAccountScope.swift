import Foundation

/// Desktop has one app account. Provider accounts never own or restrict Workspaces.
public enum MCPAccountScope: Equatable, Sendable {
    case local

    public init(argument: String) throws {
        if argument == "local" {
            self = .local

        } else {
            throw Failure.invalidArgument
        }
    }

    public enum Failure: Error, LocalizedError, Equatable {
        case invalidArgument
        case conflictingScopes

        public var errorDescription: String? {
            switch self {
            case .invalidArgument: "--account only accepts local; use --workspace to restrict Workspace access"
            case .conflictingScopes: "--account and --workspace / --workspace-id are mutually exclusive"
            }
        }
    }
}
