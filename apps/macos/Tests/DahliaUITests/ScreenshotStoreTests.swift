import DahliaAI
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import Observation
import os
@testable import DahliaUI

#if canImport(Testing)
    import AppKit
    import Testing

    @MainActor
    struct ScreenshotStoreTests {
        @Test(arguments: ["image/png", "image/jpeg"], [false, true])
        func downloadFormatMatchesResolvedPixels(mimeType: String, cropped: Bool) async throws {
            let context = try #require(CGContext(
                data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 32,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 4))
            let image = try #require(context.makeImage())
            let bytes = try #require(NSBitmapImageRep(cgImage: image).representation(
                using: mimeType == "image/png" ? .png : .jpeg, properties: [:]
            ))
            let crop = try #require(ScreenshotCropRect(x: 0.5, y: 0, width: 0.5, height: 1))
            let screenshot = MeetingScreenshotRecord(
                id: .v7(), meetingId: .v7(), capturedAt: .now,
                imageData: bytes, mimeType: mimeType, cropRect: cropped ? crop : nil
            )

            let download = try await ScreenshotCaptureStore.prepareDownload(screenshot, contentProvider: ScreenshotContentProvider())

            let expectedMIME = cropped ? "image/webp" : mimeType
            #expect(ImageEncoder.mimeType(for: download.data) == expectedMIME)
            #expect(download.fileExtension == ImageEncoder.fileExtension(for: expectedMIME))
            let size = try #require(ImageEncoder.pixelSize(of: download.data))
            #expect(size.width == (cropped ? 4 : 8))
            #expect(size.height == 4)
            #expect(screenshot.imageData == bytes)
            if !cropped { #expect(download.data == bytes) }
        }

        @Test
        func upsertMaintainsOrderAndRejectsAnotherMeeting() throws {
            let store = ScreenshotStore()
            let meetingID = UUID.v7()
            let later = makeScreenshot(meetingID: meetingID, capturedAt: .now)
            let earlier = makeScreenshot(
                meetingID: meetingID,
                capturedAt: later.capturedAt.addingTimeInterval(-10)
            )
            let otherMeeting = makeScreenshot(meetingID: UUID.v7(), capturedAt: .now)

            store.replace(meetingID: meetingID, records: [])
            let replacementRevision = store.contentRevision
            store.upsert(later)
            store.upsert(earlier)
            store.upsert(otherMeeting)

            #expect(store.records.map(\.id) == [earlier.id, later.id])
            #expect(store.contentRevision == replacementRevision + 2)

            var updated = later
            updated.mimeType = "image/jpeg"
            store.upsert(updated)
            #expect(try #require(store.records.last).mimeType == "image/jpeg")
            #expect(store.contentRevision == replacementRevision + 3)
        }

        @Test
        func removeAndClearStayScopedToTheDisplayedMeeting() {
            let store = ScreenshotStore()
            let meetingID = UUID.v7()
            let first = makeScreenshot(meetingID: meetingID, capturedAt: .now)
            let second = makeScreenshot(
                meetingID: meetingID,
                capturedAt: first.capturedAt.addingTimeInterval(1)
            )
            store.replace(meetingID: meetingID, records: [first, second])

            store.remove(ids: [first.id], meetingID: UUID.v7())
            #expect(store.records.map(\.id) == [first.id, second.id])

            store.remove(ids: [first.id], meetingID: meetingID)
            #expect(store.records.map(\.id) == [second.id])

            store.clear()
            #expect(store.meetingID == nil)
            #expect(store.records.isEmpty)
        }

        @Test
        func screenshotProjectionDoesNotPublishThroughCaptionViewModel() {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                audioHardwareQueryService: AudioHardwareQueryService(
                    availableInputDevicesProvider: { [] },
                    defaultInputDeviceIDProvider: { nil }
                ),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let captionViewModelChangeCount = OSAllocatedUnfairLock(initialState: 0)
            let screenshotStoreChangeCount = OSAllocatedUnfairLock(initialState: 0)
            withObservationTracking { _ = viewModel.isListening } onChange: {
                captionViewModelChangeCount.withLock { $0 += 1 }
            }
            withObservationTracking { _ = viewModel.screenshotCapture.screenshotStore.records } onChange: {
                screenshotStoreChangeCount.withLock { $0 += 1 }
            }

            let meetingID = UUID.v7()
            viewModel.screenshotCapture.screenshotStore.replace(meetingID: meetingID, records: [
                makeScreenshot(meetingID: meetingID, capturedAt: .now),
            ])

            #expect(captionViewModelChangeCount.withLock { $0 } == 0)
            #expect(screenshotStoreChangeCount.withLock { $0 } == 1)
        }

        private func makeScreenshot(meetingID: UUID, capturedAt: Date) -> MeetingScreenshotRecord {
            MeetingScreenshotRecord(
                id: .v7(),
                meetingId: meetingID,
                capturedAt: capturedAt,
                imageData: Data([0]),
                mimeType: "image/png"
            )
        }
    }
#endif
