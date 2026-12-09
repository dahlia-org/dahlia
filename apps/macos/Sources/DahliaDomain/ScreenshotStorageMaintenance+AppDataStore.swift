import DahliaFoundation
import Foundation

package extension ScreenshotStorageMaintenance {
    static func compactAtStartup(dbQueue: AppDataStore, minimumFreeBytes: Int = 128 * 1024 * 1024) async throws {
        try await compactAtStartup(dbQueue: dbQueue.writer, minimumFreeBytes: minimumFreeBytes)
    }
}
