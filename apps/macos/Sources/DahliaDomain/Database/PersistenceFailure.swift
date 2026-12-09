import GRDB

/// The persistence details that callers need to choose a retry or error response.
package enum PersistenceFailure: Sendable, Equatable {
    case busy
    case unavailable

    package static func classify(_ error: any Error) -> Self? {
        guard let error = error as? DatabaseError else { return nil }
        return error.resultCode == .SQLITE_BUSY || error.resultCode == .SQLITE_LOCKED ? .busy : .unavailable
    }
}
