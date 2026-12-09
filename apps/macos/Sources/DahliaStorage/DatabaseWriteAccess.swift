import GRDB

/// Transactional write capability. The caller owns when a write belongs in its workflow.
public struct DatabaseWriteAccess: Sendable {
    private let writer: any DatabaseWriter

    public init(writer: any DatabaseWriter) {
        self.writer = writer
    }

    public func write<Value>(_ operation: (Database) throws -> Value) throws -> Value {
        try writer.write(operation)
    }

    public func write<Value: Sendable>(_ operation: @escaping @Sendable (Database) throws -> Value) async throws -> Value {
        try await writer.write(operation)
    }
}
