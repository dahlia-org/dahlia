import GRDB

/// Read capability shared by app queries and the MCP helper, without exposing a writable connection.
public struct DatabaseReadAccess: Sendable {
    private let reader: any DatabaseReader

    public init(reader: any DatabaseReader) {
        self.reader = reader
    }

    public var path: String { reader.path }

    public func read<Value>(_ operation: (Database) throws -> Value) throws -> Value {
        try reader.read(operation)
    }

    public func read<Value: Sendable>(_ operation: @escaping @Sendable (Database) throws -> Value) async throws -> Value {
        try await reader.read(operation)
    }
}
