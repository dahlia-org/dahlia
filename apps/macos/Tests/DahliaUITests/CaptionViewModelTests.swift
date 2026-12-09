import Combine
import CoreAudio
import DahliaAI
import DahliaCapture
import DahliaStorage
import Dispatch
import Foundation
import GRDB
import os
@testable import DahliaDomain
@testable import DahliaFoundation
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct CaptionViewModelTests {
        private let testSettingsFixture: SettingsCatalogFixture
        private var testSettings: AppSettings { testSettingsFixture.settings }

        init() throws { testSettingsFixture = try SettingsCatalogFixture() }

        private let testWorkspaceURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)

        @Test
        func errorMessageShowsOnlyOnTheMeetingItConcernsUntilDismissed() {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                availableInputDevicesProvider: { [] },
                defaultInputDeviceIDProvider: { nil }
            )
            let failedMeetingId = UUID.v7()
            viewModel.details.currentMeetingId = failedMeetingId
            viewModel.setErrorMessage("capture failed", meetingId: failedMeetingId)
            #expect(viewModel.errorMessage == "capture failed")

            viewModel.details.currentMeetingId = UUID.v7()
            #expect(viewModel.errorMessage == nil)
            viewModel.setErrorMessage("speech unavailable", meetingId: nil)
            #expect(viewModel.errorMessage == "speech unavailable")

            viewModel.details.currentMeetingId = failedMeetingId
            #expect(viewModel.errorMessage == "capture failed")
            viewModel.dismissErrorMessage()
            #expect(viewModel.errorMessage == "speech unavailable")
            viewModel.dismissErrorMessage()
            #expect(viewModel.errorMessage == nil)
        }

        @Test(arguments: [ScreenshotCaptureSource.none, .window(42), .entireDesktop], [false, true])
        func manualScreenshotSelectionCancelsAutomaticSelection(
            source: ScreenshotCaptureSource,
            usesMenuBar: Bool
        ) throws {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                availableInputDevicesProvider: { [] },
                defaultInputDeviceIDProvider: { nil }
            )
            viewModel.screenshotCapture.selectScreenshotSource(.window(42))
            viewModel.screenshotCapture.selectScreenshotWindow(openedBy: Task { nil }, titlesBeforeOpening: Task { [:] })
            let selectionTask = try #require(viewModel.screenshotCapture.meetingWindowSelectionTask)

            if usesMenuBar {
                MenuBarRecordingState(viewModel: viewModel).selectScreenshotSource(source)
            } else {
                viewModel.screenshotCapture.selectScreenshotSource(source)
            }

            #expect(selectionTask.isCancelled)
            #expect(viewModel.screenshotCapture.screenshotCaptureSource == source)
        }

        @Test
        func failedRecordingStartCancelsMeetingWindowSelectionBeforePlainRetry() async throws {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                availableInputDevicesProvider: { [] },
                defaultInputDeviceIDProvider: { nil }
            )
            viewModel.microphoneSelection = .none
            viewModel.isSystemAudioEnabled = false
            let database = try AppDatabaseManager(path: ":memory:")
            let reservation = try #require(viewModel.reserveRecordingStart())
            viewModel.screenshotCapture.selectScreenshotWindow(openedBy: Task { nil }, titlesBeforeOpening: Task { [:] })
            let selectionTask = try #require(viewModel.screenshotCapture.meetingWindowSelectionTask)

            await viewModel.startListening(
                dbQueue: database.dataStore,
                projectURL: nil,
                workspaceId: .v7(),
                projectId: nil,
                workspaceURL: nil,
                reservation: reservation
            )

            #expect(!viewModel.isListening)
            #expect(!viewModel.isRecordingStartPending)
            #expect(selectionTask.isCancelled)
            _ = try #require(viewModel.reserveRecordingStart())
            #expect(selectionTask.isCancelled)
            #expect(viewModel.screenshotCapture.screenshotCaptureSource == .none)
        }

        @Test
        func recordingStartReservationRejectsMeetingCreationAndDraftMaterialization() async throws {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let database = try AppDatabaseManager(path: ":memory:")
            let event = CalendarEvent(
                id: "primary::event-1",
                calendarID: "primary",
                calendarName: "Primary",
                calendarColorHex: nil,
                platformId: "event-1",
                title: "Design review",
                description: "",
                icalUid: "event-1@google.com",
                startDate: Date(timeIntervalSince1970: 1_776_384_000),
                endDate: Date(timeIntervalSince1970: 1_776_387_600),
                isAllDay: false,
                conferenceURI: nil
            )
            viewModel.details.beginDraftMeeting(
                from: event,
                dbQueue: database.dataStore,
                workspaceURL: testWorkspaceURL
            )
            let draftId = viewModel.details.draftMeeting?.id

            _ = try #require(viewModel.reserveRecordingStart())
            let recordingMeetingId = UUID.v7()
            viewModel.details.currentMeetingId = recordingMeetingId
            await viewModel.details.createEmptyMeeting(
                dbQueue: database.dataStore,
                projectURL: nil,
                workspaceId: UUID.v7(),
                projectId: nil,
                workspaceURL: testWorkspaceURL
            )
            viewModel.details.beginDraftMeeting(
                from: event,
                dbQueue: database.dataStore,
                workspaceURL: testWorkspaceURL
            )

            #expect(viewModel.isRecordingLifecycleBusy)
            #expect(!viewModel.canBeginRecording)
            #expect(viewModel.reserveRecordingStart() == nil)
            #expect(viewModel.details.currentMeetingId == recordingMeetingId)
            #expect(viewModel.details.draftMeeting?.id == draftId)
            #expect(await viewModel.details.materializeDraftMeeting() == nil)
        }

        @Test
        func systemDefaultMicrophoneSelectionResolvesCurrentDefaultDevice() async {
            let inputProvider = MutableMicrophoneInputProvider(
                defaultDeviceID: AudioDeviceID(202),
                devices: [
                    MicrophoneDevice(id: 101, name: "Poly Sync 20"),
                    MicrophoneDevice(id: 202, name: "MacBook Pro Mic", isBuiltIn: true),
                ]
            )
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                availableInputDevicesProvider: { inputProvider.devices },
                defaultInputDeviceIDProvider: { inputProvider.defaultDeviceID }
            )
            await viewModel.refreshAvailableMicrophones()

            #expect(viewModel.microphoneSelection == MicrophoneSelection.systemDefault)
            #expect(viewModel.selectedMicrophoneID == 202)
            #expect(viewModel.selectedBuiltInMicrophoneID == 202)
            #expect(viewModel.microphoneCaptureDeviceID == nil)

            inputProvider.defaultDeviceID = 101
            await viewModel.refreshAvailableMicrophones()

            #expect(viewModel.selectedMicrophoneID == 101)
            #expect(viewModel.selectedBuiltInMicrophoneID == nil)
            #expect(viewModel.microphoneCaptureDeviceID == nil)
        }

        @Test
        func explicitMicrophoneSelectionPinsCaptureDevice() {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                availableInputDevicesProvider: { [MicrophoneDevice(id: 101, name: "USB Mic")] },
                defaultInputDeviceIDProvider: { AudioDeviceID(202) }
            )

            viewModel.microphoneSelection = .device(101)

            #expect(viewModel.microphoneCaptureDeviceID == 101)
        }

        @Test
        func inputVolumeControlTargetsOnlyTheSelectedBuiltInMicrophone() async {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                availableInputDevicesProvider: {
                    [
                        MicrophoneDevice(id: 101, name: "MacBook Pro Microphone", isBuiltIn: true),
                        MicrophoneDevice(id: 202, name: "USB Mic"),
                    ]
                },
                defaultInputDeviceIDProvider: { 101 }
            )
            await viewModel.refreshAvailableMicrophones()

            #expect(viewModel.selectedBuiltInMicrophoneID == 101)

            viewModel.microphoneSelection = .device(202)
            #expect(viewModel.selectedBuiltInMicrophoneID == nil)

            viewModel.microphoneSelection = .none
            #expect(viewModel.selectedBuiltInMicrophoneID == nil)
        }

        @Test
        func missingSelectedMicrophoneFallsBackToSystemDefaultSelection() async {
            let inputProvider = MutableMicrophoneInputProvider(
                defaultDeviceID: AudioDeviceID(202),
                devices: [
                    MicrophoneDevice(id: 101, name: "Poly Sync 20"),
                    MicrophoneDevice(id: 202, name: "MacBook Pro Mic"),
                ]
            )
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                availableInputDevicesProvider: { inputProvider.devices },
                defaultInputDeviceIDProvider: { inputProvider.defaultDeviceID }
            )
            await viewModel.refreshAvailableMicrophones()

            viewModel.microphoneSelection = .device(101)
            inputProvider.devices = [MicrophoneDevice(id: 202, name: "MacBook Pro Mic")]
            await viewModel.refreshAvailableMicrophones()

            #expect(viewModel.microphoneSelection == MicrophoneSelection.systemDefault)
            #expect(viewModel.selectedMicrophoneID == 202)
        }

        @Test
        func transientEmptyDeviceListDoesNotDiscardExplicitSelection() async {
            let inputProvider = MutableMicrophoneInputProvider(
                defaultDeviceID: AudioDeviceID(101),
                devices: [MicrophoneDevice(id: 101, name: "USB Mic")]
            )
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                availableInputDevicesProvider: { inputProvider.devices },
                defaultInputDeviceIDProvider: { inputProvider.defaultDeviceID }
            )
            await viewModel.refreshAvailableMicrophones()
            viewModel.microphoneSelection = .device(101)

            inputProvider.devices = []
            inputProvider.defaultDeviceID = nil
            await viewModel.refreshAvailableMicrophones()

            #expect(viewModel.microphoneSelection == .device(101))
            #expect(viewModel.isMicEnabled)
        }

        @Test
        func unsupportedLocaleFallsBackToPreferredSupportedLanguageVariant() {
            let supportedLocales = [
                Locale(identifier: "en_AU"),
                Locale(identifier: "en_US"),
                Locale(identifier: "ja_JP"),
            ]

            let resolved = RecordingStore.resolvedSupportedLocaleIdentifier(
                preferredIdentifier: "en_JP",
                supportedLocales: supportedLocales
            )

            #expect(resolved == "en_US")
        }

        @Test
        func localeIdentifierExtensionsAreStrippedBeforeSupportLookup() {
            let supportedLocales = [
                Locale(identifier: "en_US"),
                Locale(identifier: "ja_JP"),
            ]

            let resolved = RecordingStore.resolvedSupportedLocaleIdentifier(
                preferredIdentifier: "ja_JP@calendar=iso8601",
                supportedLocales: supportedLocales
            )

            #expect(resolved == "ja_JP")
        }

        @Test
        func liveBatchTranslationVisibilityUsesLiveRecognitionLocale() {
            let settings = testSettings
            let previousValues = (
                settings.transcriptionLocale,
                settings.liveSubtitleLocale,
                settings.liveSubtitleTranslationEnabled,
                settings.liveSubtitleTranslationTargetLanguage
            )
            defer {
                settings.transcriptionLocale = previousValues.0
                settings.liveSubtitleLocale = previousValues.1
                settings.liveSubtitleTranslationEnabled = previousValues.2
                settings.liveSubtitleTranslationTargetLanguage = previousValues.3
            }
            settings.transcriptionLocale = "en_US"
            settings.liveSubtitleLocale = "ja_JP"
            settings.liveSubtitleTranslationEnabled = true
            settings.liveSubtitleTranslationTargetLanguage = "en"

            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            viewModel.isListening = true
            #expect(viewModel.showsTranscriptTranslations)

            viewModel.isListening = false
            #expect(!viewModel.showsTranscriptTranslations)
        }

        @Test
        func liveSubtitleTranslationUsesCurrentRecognitionLanguage() {
            let settings = testSettings
            let previousValues = (
                settings.transcriptionLocale,
                settings.liveSubtitleLocale,
                settings.liveSubtitleTranslationEnabled,
                settings.liveSubtitleTranslationTargetLanguage
            )
            defer {
                settings.transcriptionLocale = previousValues.0
                settings.liveSubtitleLocale = previousValues.1
                settings.liveSubtitleTranslationEnabled = previousValues.2
                settings.liveSubtitleTranslationTargetLanguage = previousValues.3
            }
            settings.transcriptionLocale = "ja_JP"
            settings.liveSubtitleLocale = "en_US"
            settings.liveSubtitleTranslationEnabled = true
            settings.liveSubtitleTranslationTargetLanguage = "en"

            #expect(!settings.isLiveSubtitleTranslationEffectivelyEnabled)

            settings.liveSubtitleLocale = "ja_JP"

            #expect(settings.isLiveSubtitleTranslationEffectivelyEnabled)
        }

        @Test
        func selectingActiveRecordingMeetingKeepsLiveTranscriptStore() throws {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let dbQueue = try DatabaseQueue(path: ":memory:")
            let meetingId = UUID.v7()
            let initialSegment = TranscriptSegment(
                startTime: Date(),
                text: "live transcript",
                isConfirmed: true,
                audioSource: "mic"
            )

            viewModel.isListening = true
            viewModel.details.currentMeetingId = meetingId
            viewModel.details.currentWorkspaceURL = testWorkspaceURL
            viewModel.details.store.loadSegments([initialSegment])

            let storeIdentity = ObjectIdentifier(viewModel.details.store)

            viewModel.details.loadMeeting(
                meetingId,
                dbQueue: dbQueue,
                projectURL: nil,
                projectId: nil,
                workspaceURL: testWorkspaceURL
            )

            #expect(ObjectIdentifier(viewModel.details.store) == storeIdentity)
            #expect(viewModel.details.store.segments == [initialSegment])
            #expect(viewModel.recordingMeetingId == meetingId)
        }

        @Test
        func currentMeetingHasTranscriptSegmentsTracksStoreContents() {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let segment = TranscriptSegment(
                startTime: Date(),
                text: "confirmed transcript",
                isConfirmed: true,
                audioSource: "mic"
            )

            #expect(!viewModel.details.currentMeetingHasTranscriptSegments)

            viewModel.details.store.loadSegments([segment])
            #expect(viewModel.details.currentMeetingHasTranscriptSegments)

            viewModel.details.store.clear()
            #expect(!viewModel.details.currentMeetingHasTranscriptSegments)
        }

        @Test
        func structuredActionItemsCountAsDisplayableSummaryContent() {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            viewModel.summaries.currentSummaryDocument = SummaryDocument(
                title: "",
                sections: [],
                actionItems: [SummaryActionItem(title: "Send notes", assignee: "Aki")]
            )

            #expect(viewModel.summaries.hasCurrentMeetingSummary)
        }

        @Test
        func canGenerateSummaryRemainsEnabledWhileListening() {
            let viewModel = summaryReadyViewModel()

            #expect(viewModel.summaries.canGenerateSummary)

            viewModel.isListening = true

            #expect(viewModel.summaries.canGenerateSummary)
        }

        @Test
        func commandsAreDisabledWhileFinalizingRecording() {
            let viewModel = summaryReadyViewModel()
            let freshViewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )

            #expect(viewModel.summaries.canGenerateSummary)
            #expect(freshViewModel.canSwitchWorkspace)

            viewModel.isFinalizingRecording = true
            freshViewModel.isFinalizingRecording = true
            viewModel.summaries.triggerManualSummary()

            #expect(!viewModel.summaries.canGenerateSummary)
            #expect(!freshViewModel.canSwitchWorkspace)
            #expect(!viewModel.summaries.requestShowSummaryTab)
            #expect(viewModel.summaries.summaryGeneratingMeetingIDs.isEmpty)
        }

        @Test
        func canGenerateSummaryRemainsEnabledWhileAnotherMeetingSummaryIsGenerating() {
            let viewModel = summaryReadyViewModel()
            let currentMeetingID = viewModel.details.currentMeetingId

            #expect(viewModel.summaries.canGenerateSummary)

            viewModel.summaries.summaryGeneratingMeetingIDs = [UUID.v7()]

            #expect(viewModel.summaries.canGenerateSummary)
            #expect(currentMeetingID != nil)
        }

        @Test
        func canGenerateSummaryIsDisabledForTheGeneratingMeeting() throws {
            let viewModel = summaryReadyViewModel()
            let currentMeetingID = try #require(viewModel.details.currentMeetingId)

            viewModel.summaries.summaryGeneratingMeetingIDs = [currentMeetingID]

            #expect(!viewModel.summaries.canGenerateSummary)
        }

        @Test
        func retryInitialMeetingLoadRestoresMetadataAsWellAsTranscriptPage() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let meetingId = UUID.v7()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let workspace = WorkspaceRecord(
                id: .v7(),
                path: testWorkspaceURL.path,
                name: "Retry Workspace",
                createdAt: .now,
                lastOpenedAt: .now
            )
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                try MeetingRecord(
                    id: meetingId,
                    workspaceId: workspace.id,
                    projectId: nil,
                    name: "Recovered",
                    createdAt: .now,
                    updatedAt: .now
                ).insert(db)
                try MeetingNoteRecord(
                    meetingId: meetingId,
                    text: "metadata restored",
                    createdAt: .now,
                    updatedAt: .now
                ).insert(db)
                try db.execute(sql: "ALTER TABLE notes RENAME TO notes_unavailable")
            }

            viewModel.details.loadMeeting(
                meetingId,
                dbQueue: database.dataStore,
                projectURL: nil,
                projectId: nil,
                workspaceURL: testWorkspaceURL
            )
            try await waitUntil { viewModel.details.store.requiresFullMeetingReload }
            try await database.dbQueue.write { db in
                try db.execute(sql: "ALTER TABLE notes_unavailable RENAME TO notes")
            }

            viewModel.details.retryInitialMeetingLoad()
            try await waitUntil {
                !viewModel.details.store.isLoadingInitialPage && viewModel.details.store.pageLoadError == nil
            }

            #expect(viewModel.notes.text == "metadata restored")
            #expect(!viewModel.details.store.requiresFullMeetingReload)
        }

        @Test
        func noMeetingSwitchResetsTheStoreWhileFinalizingRecording() async throws {
            /// Every entry point that swaps the current meeting must leave the in-flight recording's
            /// segments alone until finalization completes.
            func expectStorePreserved(_ switchMeeting: (RecordingStore) async throws -> Void) async throws {
                let viewModel = summaryReadyViewModel()
                let originalMeetingId = try #require(viewModel.details.currentMeetingId)
                let originalSegments = viewModel.details.store.segments

                viewModel.isFinalizingRecording = true
                try await switchMeeting(viewModel)

                #expect(viewModel.details.currentMeetingId == originalMeetingId)
                #expect(viewModel.details.store.segments == originalSegments)
            }

            try await expectStorePreserved { viewModel in
                let dbQueue = try DatabaseQueue(path: ":memory:")
                viewModel.details.loadMeeting(
                    UUID.v7(),
                    dbQueue: dbQueue,
                    projectURL: nil,
                    projectId: nil,
                    workspaceURL: testWorkspaceURL
                )
            }
            try await expectStorePreserved { viewModel in
                viewModel.details.clearCurrentMeeting()
            }
            try await expectStorePreserved { viewModel in
                try await viewModel.details.createEmptyMeeting(
                    dbQueue: DatabaseQueue(path: ":memory:"),
                    projectURL: nil,
                    workspaceId: UUID.v7(),
                    projectId: nil,
                    workspaceURL: testWorkspaceURL
                )
            }
        }

        private func summaryReadyViewModel() -> RecordingStore {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let segment = TranscriptSegment(
                startTime: Date(),
                text: "confirmed transcript",
                isConfirmed: true,
                audioSource: "mic"
            )

            viewModel.details.currentMeetingId = UUID.v7()
            viewModel.details.currentWorkspaceURL = testWorkspaceURL
            viewModel.details.store.loadSegments([segment])

            return viewModel
        }

        @Test
        func beginDraftMeetingDoesNotPersistMeetingRecord() throws {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let database = try AppDatabaseManager(path: ":memory:")
            let event = CalendarEvent(
                id: "primary::event-1",
                calendarID: "primary",
                calendarName: "Primary",
                calendarColorHex: "#4285F4",
                platformId: "event-1",
                title: "Design review",
                description: "Review launch checklist",
                icalUid: "event-1@google.com",
                startDate: Date(timeIntervalSince1970: 1_776_384_000),
                endDate: Date(timeIntervalSince1970: 1_776_387_600),
                isAllDay: false,
                conferenceURI: URL(string: "https://meet.google.com/test-link")
            )
            let workspaceId = UUID.v7()
            try database.dbQueue.write { db in
                try WorkspaceRecord(
                    id: workspaceId,
                    path: testWorkspaceURL.path,
                    name: "Test Workspace",
                    createdAt: Date(),
                    lastOpenedAt: Date()
                ).insert(db)
            }

            viewModel.details.beginDraftMeeting(
                from: event,
                dbQueue: database.dataStore,
                workspaceURL: testWorkspaceURL
            )

            let counts = try database.dbQueue.read { db in
                try (
                    MeetingRecord.fetchCount(db),
                    CalendarEventRecord.fetchCount(db)
                )
            }

            #expect(viewModel.details.hasDraftMeeting)
            #expect(viewModel.details.draftMeetingTitle == "Design review")
            #expect(counts.0 == 0)
            #expect(counts.1 == 0)
        }

        @Test
        func clearCurrentMeetingDiscardsDraftMeeting() throws {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let event = CalendarEvent(
                id: "primary::event-1",
                calendarID: "primary",
                calendarName: "Primary",
                calendarColorHex: "#4285F4",
                platformId: "event-1",
                title: "Design review",
                description: "",
                icalUid: "event-1@google.com",
                startDate: Date(timeIntervalSince1970: 1_776_384_000),
                endDate: Date(timeIntervalSince1970: 1_776_387_600),
                isAllDay: false,
                conferenceURI: nil
            )

            try viewModel.details.beginDraftMeeting(
                from: event,
                dbQueue: DatabaseQueue(path: ":memory:"),
                workspaceURL: testWorkspaceURL
            )
            viewModel.details.clearCurrentMeeting()

            #expect(!viewModel.details.hasDraftMeeting)
            #expect(viewModel.details.currentMeetingId == nil)
        }

        @Test
        func projectNavigationPreservesDraftMeeting() throws {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let event = CalendarEvent(
                id: "primary::event-1",
                calendarID: "primary",
                calendarName: "Primary",
                calendarColorHex: "#4285F4",
                platformId: "event-1",
                title: "Design review",
                description: "Discuss the rollout",
                icalUid: "event-1@google.com",
                startDate: Date(timeIntervalSince1970: 1_776_384_000),
                endDate: Date(timeIntervalSince1970: 1_776_387_600),
                isAllDay: false,
                conferenceURI: nil
            )
            try viewModel.details.beginDraftMeeting(
                from: event,
                dbQueue: DatabaseQueue(path: ":memory:"),
                workspaceURL: testWorkspaceURL
            )
            viewModel.details.updateDraftMeetingTitle("Edited title")

            viewModel.details.clearCurrentMeetingForProjectNavigation()

            #expect(viewModel.details.hasDraftMeeting)
            #expect(viewModel.details.draftMeetingTitle == "Edited title")
        }

        @Test
        func failedQuickRecordingPreservesDraftMeeting() async throws {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                availableInputDevicesProvider: { [] },
                defaultInputDeviceIDProvider: { nil }
            )
            viewModel.microphoneSelection = .none
            viewModel.isSystemAudioEnabled = true
            let database = try AppDatabaseManager(path: ":memory:")
            let dbQueue = database.dbQueue
            let projectId = UUID.v7()
            let projectURL = testWorkspaceURL.appending(path: "Projects/Design", directoryHint: .isDirectory)
            let event = CalendarEvent(
                id: "primary::event-1",
                calendarID: "primary",
                calendarName: "Primary",
                calendarColorHex: "#4285F4",
                platformId: "event-1",
                title: "Design review",
                description: "Discuss the rollout",
                icalUid: "event-1@google.com",
                startDate: Date(timeIntervalSince1970: 1_776_384_000),
                endDate: Date(timeIntervalSince1970: 1_776_387_600),
                isAllDay: false,
                conferenceURI: URL(string: "https://meet.google.com/test-link")
            )
            viewModel.details.beginDraftMeeting(
                from: event,
                dbQueue: dbQueue,
                projectURL: projectURL,
                projectId: projectId,
                projectName: "Projects/Design",
                workspaceURL: testWorkspaceURL
            )
            viewModel.details.updateDraftMeetingTitle("Edited design review")
            let reportedStartFailure = OSAllocatedUnfairLock(initialState: false)
            let errorObservation = MainActorObservation(read: { viewModel.recordingStartFailures }, receive: { failures in
                if !failures.isEmpty {
                    reportedStartFailure.withLock { $0 = true }
                }
            })
            defer { errorObservation.cancel() }
            let databaseAccessStarted = AsyncStream<Void>.makeStream()
            let releaseDatabase = DispatchSemaphore(value: 0)
            let blockingDatabaseTask = Task.detached {
                try dbQueue.read { _ in
                    databaseAccessStarted.continuation.yield()
                    releaseDatabase.wait()
                }
                databaseAccessStarted.continuation.finish()
            }
            var databaseAccessIterator = databaseAccessStarted.stream.makeAsyncIterator()
            _ = await databaseAccessIterator.next()
            defer { releaseDatabase.signal() }

            let recordingStartTask = Task {
                await viewModel.startListening(
                    dbQueue: dbQueue,
                    projectURL: nil,
                    workspaceId: UUID.v7(),
                    projectId: nil,
                    workspaceURL: testWorkspaceURL,
                    initialMeetingName: "Quick recording 2026-08-15 12:34:56",
                    usesDraftMeeting: false
                )
            }
            try await waitUntil { viewModel.details.currentProjectId == nil }
            viewModel.details.updateDraftMeetingTitle("Edited while recording starts")
            viewModel.notes.text = "Keep the latest draft note"
            viewModel.details.setExplicitProjectContext(projectURL: nil, projectId: nil, projectName: nil)
            releaseDatabase.signal()
            await recordingStartTask.value
            try await blockingDatabaseTask.value

            #expect(viewModel.details.hasDraftMeeting)
            #expect(viewModel.details.draftMeetingTitle == "Edited while recording starts")
            #expect(viewModel.details.draftMeeting?.linkedCalendarEvent == event)
            #expect(viewModel.details.currentProjectURL == nil)
            #expect(viewModel.details.currentProjectId == nil)
            #expect(viewModel.details.currentProjectName == nil)
            #expect(viewModel.notes.text == "Keep the latest draft note")
            #expect(!viewModel.isListening)
            #expect(reportedStartFailure.withLock { $0 })
        }

        @Test
        func materializeDraftMeetingWithoutExportFolderPersistsMeetingAndCalendarEvent() async throws {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let database = try AppDatabaseManager(path: ":memory:")
            let workspaceId = UUID.v7()
            try await database.dbQueue.write { db in
                try WorkspaceRecord(
                    id: workspaceId,
                    path: nil,
                    name: "Test Workspace",
                    createdAt: Date(),
                    lastOpenedAt: Date()
                ).insert(db)
            }
            let previousWorkspace = testSettings.currentWorkspace
            testSettings.currentWorkspace = WorkspaceRecord(
                id: workspaceId,
                path: nil,
                name: "Test Workspace",
                createdAt: Date(),
                lastOpenedAt: Date()
            )
            defer { testSettings.currentWorkspace = previousWorkspace }

            viewModel.details.beginDraftMeeting(
                from: CalendarEvent(
                    id: "primary::event-1",
                    calendarID: "primary",
                    calendarName: "Primary",
                    calendarColorHex: "#4285F4",
                    platformId: "event-1",
                    title: "Design review",
                    description: "Review launch checklist",
                    icalUid: "event-1@google.com",
                    startDate: Date(timeIntervalSince1970: 1_776_384_000),
                    endDate: Date(timeIntervalSince1970: 1_776_387_600),
                    isAllDay: false,
                    conferenceURI: URL(string: "https://meet.google.com/test-link")
                ),
                dbQueue: database.dataStore,
                workspaceURL: nil
            )

            let meetingId = try #require(
                await viewModel.details.materializeDraftMeeting()
            )
            let persisted = try await database.dbQueue.read { db in
                let meeting = try MeetingRecord.fetchOne(db, key: meetingId)
                let calendarEvent = try linkedCalendarEvent(meetingId: meetingId, in: db)
                let source = try CalendarEventSourceRecord
                    .filter(Column("platform") == CalendarEventPlatform.googleCalendar)
                    .filter(Column("platform_id") == "event-1")
                    .fetchOne(db)
                return try (
                    #require(meeting),
                    #require(calendarEvent),
                    #require(source)
                )
            }

            #expect(persisted.0.name == "Design review")
            #expect(persisted.0.calendarEventIcalUid == "event-1@google.com")
            #expect(persisted.0.calendarEventRecurrenceId?.isEmpty == true)
            #expect(persisted.1.conferenceURI == "https://meet.google.com/test-link")
            #expect(persisted.2.platformId == "event-1")
            #expect(!viewModel.details.hasDraftMeeting)
            #expect(viewModel.details.currentMeetingId == meetingId)
        }

        @Test
        func updatingWorkspaceExportFolderRefreshesDraftProjectURL() throws {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let database = try AppDatabaseManager(path: ":memory:")
            viewModel.details.beginDraftMeeting(
                dbQueue: database.dataStore,
                projectName: "Parent/Child",
                workspaceURL: nil
            )

            viewModel.details.updateWorkspaceExportFolder(testWorkspaceURL)

            let expected = testWorkspaceURL.appending(path: "Parent/Child", directoryHint: .isDirectory)
            #expect(viewModel.details.currentWorkspaceURL == testWorkspaceURL)
            #expect(viewModel.details.currentProjectURL == expected)
            #expect(viewModel.details.draftMeeting?.projectURL == expected)
        }

        @Test
        func removingWorkspaceExportFolderRefreshesNavigatedRecordingContext() throws {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let database = try AppDatabaseManager(path: ":memory:")
            let recordingMeetingID = UUID.v7()
            viewModel.isListening = true
            viewModel.details.currentMeetingId = recordingMeetingID
            viewModel.details.currentWorkspaceURL = testWorkspaceURL
            viewModel.details.setExplicitProjectContext(
                projectURL: testWorkspaceURL.appending(path: "Parent/Child", directoryHint: .isDirectory),
                projectId: UUID.v7(),
                projectName: "Parent/Child"
            )
            viewModel.details.loadMeeting(
                UUID.v7(),
                dbQueue: database.dataStore,
                projectURL: nil,
                projectId: nil,
                workspaceURL: testWorkspaceURL
            )

            viewModel.details.updateWorkspaceExportFolder(nil)
            viewModel.details.returnToRecordingMeeting()

            #expect(viewModel.details.currentMeetingId == recordingMeetingID)
            #expect(viewModel.details.currentWorkspaceURL == nil)
            #expect(viewModel.details.currentProjectURL == nil)
            #expect(viewModel.details.currentProjectName == "Parent/Child")
        }

        @Test
        func materializeDraftMeetingPersistsMacCalendarEventPlatform() async throws {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let database = try AppDatabaseManager(path: ":memory:")
            let workspaceId = UUID.v7()
            try await database.dbQueue.write { db in
                try WorkspaceRecord(
                    id: workspaceId,
                    path: testWorkspaceURL.path,
                    name: "Test Workspace",
                    createdAt: Date(),
                    lastOpenedAt: Date()
                ).insert(db)
            }
            let previousWorkspace = testSettings.currentWorkspace
            testSettings.currentWorkspace = WorkspaceRecord(
                id: workspaceId,
                path: testWorkspaceURL.path,
                name: "Test Workspace",
                createdAt: Date(),
                lastOpenedAt: Date()
            )
            defer { testSettings.currentWorkspace = previousWorkspace }

            viewModel.details.beginDraftMeeting(
                from: CalendarEvent(
                    id: "local::mac-event-1",
                    calendarID: "local",
                    calendarName: "Local",
                    calendarColorHex: "#FF9500",
                    platform: CalendarEventPlatform.macOSCalendar,
                    platformId: "mac-event-1::1776384000",
                    title: "Mac event review",
                    description: "Local calendar notes",
                    icalUid: "mac-event-1@local",
                    startDate: Date(timeIntervalSince1970: 1_776_384_000),
                    endDate: Date(timeIntervalSince1970: 1_776_387_600),
                    isAllDay: false,
                    conferenceURI: URL(string: "https://zoom.us/j/123456789")
                ),
                dbQueue: database.dataStore,
                workspaceURL: testWorkspaceURL
            )

            let meetingId = try #require(
                await viewModel.details.materializeDraftMeeting()
            )
            let persisted = try await database.dbQueue.read { db in
                let calendarEvent = try linkedCalendarEvent(meetingId: meetingId, in: db)
                let source = try CalendarEventSourceRecord
                    .filter(Column("platform") == CalendarEventPlatform.macOSCalendar)
                    .filter(Column("platform_id") == "mac-event-1::1776384000")
                    .fetchOne(db)
                return try (#require(calendarEvent), #require(source))
            }

            #expect(persisted.0.icalUid == "mac-event-1@local")
            #expect(persisted.0.conferenceURI == "https://zoom.us/j/123456789")
            #expect(persisted.1.platform == CalendarEventPlatform.macOSCalendar)
        }

        private func waitUntil(
            _ condition: @escaping @MainActor () -> Bool
        ) async throws {
            if await pollUntil({ condition() }) { return }
            Issue.record("Timed out waiting for asynchronous view model state")
        }

    }

    private final class MutableMicrophoneInputProvider: @unchecked Sendable {
        var defaultDeviceID: AudioDeviceID?
        var devices: [MicrophoneDevice]

        init(defaultDeviceID: AudioDeviceID?, devices: [MicrophoneDevice]) {
            self.defaultDeviceID = defaultDeviceID
            self.devices = devices
        }
    }

#endif

private func linkedCalendarEvent(meetingId: UUID, in db: Database) throws -> CalendarEventRecord? {
    guard let meeting = try MeetingRecord.fetchOne(db, key: meetingId),
          let icalUid = meeting.calendarEventIcalUid,
          let recurrenceId = meeting.calendarEventRecurrenceId
    else { return nil }

    return try CalendarEventRecord.fetch(
        key: CalendarEventKey(icalUid: icalUid, recurrenceId: recurrenceId),
        in: db
    )
}
