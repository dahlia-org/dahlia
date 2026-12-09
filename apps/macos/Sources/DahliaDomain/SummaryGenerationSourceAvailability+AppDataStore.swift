import DahliaFoundation
import Foundation

package extension SummaryGenerationSourceAvailability {
    static func load(meetingIDs: Set<UUID>, supportedSources: Set<SummaryGenerationSource>, dbQueue: AppDataStore) async throws -> Self {
        try await load(meetingIDs: meetingIDs, supportedSources: supportedSources, dbQueue: dbQueue.writer)
    }
}
