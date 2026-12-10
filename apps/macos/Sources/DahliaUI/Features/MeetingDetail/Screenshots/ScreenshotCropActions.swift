import DahliaFoundation
import Foundation

@MainActor
package struct ScreenshotCropActions {
    package var original: (MeetingScreenshotRecord) async throws -> Data
    package var save: (MeetingScreenshotRecord, ScreenshotCropRect?) async throws -> MeetingScreenshotRecord
}
