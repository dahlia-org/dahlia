import DahliaAI
import DahliaCapture
import DahliaFoundation
import DahliaStorage
import Foundation
import Observation
import os
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct ScreenshotStoreTests {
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
