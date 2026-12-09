import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Saved calendar metadata refreshes only from a successfully loaded provider snapshot.
package struct CalendarEventWriteStore: Sendable {
    private let database: any DatabaseWriter
    package init(database: any DatabaseWriter) { self.database = database }

    package func refreshLinked(events: [CalendarEvent]) async throws {
        try await database.write { try CalendarEventRecord.refreshLinked(events: events, now: .now, in: $0) }
    }
}
