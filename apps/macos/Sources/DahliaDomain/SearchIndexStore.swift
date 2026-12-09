import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Owns search-job leases and index transactions; AI work never runs inside a SQLite closure.
package struct SearchIndexStore: Sendable {
    let dbQueue: any DatabaseWriter
    package init(database: any DatabaseWriter) { dbQueue = database }

    package typealias DictionaryConfiguration = SearchDictionaryConfiguration
    package typealias PreparedDictionary = PreparedSearchDictionary
    package typealias Workspace = WorkspaceRecord
    package typealias Project = ProjectRecord
    package typealias DocumentProjection = SearchDocumentProjection

    package nonisolated static func isTransientDatabaseError(_ error: Error) -> Bool {
        guard let error = error as? DatabaseError else { return false }
        return error.resultCode == .SQLITE_BUSY || error.resultCode == .SQLITE_LOCKED
    }

    package nonisolated static func errorCode(_ error: Error) -> String {
        if let error = error as? DatabaseError {
            return "sqlite:\(error.resultCode.rawValue):\(error.extendedResultCode.rawValue)"
        }
        if let error = error as? any LocalizedError, let description = error.errorDescription {
            return description
        }
        return String(describing: type(of: error))
    }

    package static func databaseFailure(_ error: any Error) -> (isTransient: Bool, code: String)? {
        guard let error = error as? DatabaseError else { return nil }
        return (isTransientDatabaseError(error), "sqlite:\(error.resultCode.rawValue):\(error.extendedResultCode.rawValue)")
    }
}
