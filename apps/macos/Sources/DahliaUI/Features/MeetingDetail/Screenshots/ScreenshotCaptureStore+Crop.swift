import DahliaDomain
import DahliaFoundation
import Foundation

package extension ScreenshotCaptureStore {
    var cropActions: ScreenshotCropActions {
        ScreenshotCropActions(
            original: { [self] screenshot in
                guard let database = currentDbQueue, currentMeetingId == screenshot.meetingId else {
                    throw ScreenshotContentError.unavailable
                }
                return try await contentProvider.content(id: screenshot.id, applyingCrop: false, dbQueue: database).data
            },
            save: { [self] screenshot, cropRect in
                guard let database = currentDbQueue, currentMeetingId == screenshot.meetingId else {
                    throw ScreenshotContentError.unavailable
                }
                let updated = try await ScreenshotWriteStore(database: database).updateCrop(of: screenshot, to: cropRect)
                await screenshotImageLoader.remove(screenshotID: screenshot.id)
                if currentMeetingId == updated.meetingId { screenshotStore.upsert(updated) }
                return updated
            }
        )
    }
}
