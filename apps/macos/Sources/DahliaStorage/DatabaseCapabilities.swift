import Foundation
import GRDB

/// A connection's read capability. SQL stays in Storage and feature data stores.
public protocol ReadDatabase: AnyObject, Sendable {
    var reader: any DatabaseReader { get }
    func read<Value>(_ operation: (Database) throws -> Value) throws -> Value
    func read<Value: Sendable>(_ operation: @Sendable (Database) throws -> Value) async throws -> Value
}

/// Transactional writes use the same connection and ordering as its read capability.
public protocol WriteDatabase: ReadDatabase {
    var writer: any DatabaseWriter { get }
    func write<Value>(_ operation: (Database) throws -> Value) throws -> Value
    func write<Value: Sendable>(_ operation: @Sendable (Database) throws -> Value) async throws -> Value
}

public extension WriteDatabase {
    var reader: any DatabaseReader { writer }
}

package extension ReadDatabase {
    var path: String { reader.path }
    var identity: ObjectIdentifier { ObjectIdentifier(reader) }

}

extension DatabaseQueue: WriteDatabase {
    public var writer: any DatabaseWriter { self }
}

extension DatabasePool: WriteDatabase {
    public var writer: any DatabaseWriter { self }
}
