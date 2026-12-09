import DahliaDomain
import Foundation

package extension MeetingRepository {
    nonisolated static func screenshotImageData(
        id: UUID,
        workspaceID: UUID,
        dbQueue: any WriteDatabase,
        contentProvider: ScreenshotContentProvider = ScreenshotContentProvider()
    ) async throws -> Data? {
        let exists = try await ScreenshotReadStore(database: dbQueue).contains(id: id, workspaceID: workspaceID)
        guard exists == true else { return nil }
        return try await contentProvider.content(id: id, variant: .thumbnail, dbQueue: dbQueue).data
    }

}
