import DahliaFoundation
import DahliaStorage
import Foundation
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import DahliaAI
    import Testing

    @MainActor
    struct ChatMeetingReviewShortcutTests {
        @Test
        func promptInvokesOnlyTheSkill() {
            let prompt = ChatMeetingReviewShortcut.prompt

            #expect(prompt == "$meeting-reviewer")
            #expect(ChatMeetingReviewShortcut.title == L10n.chatMeetingReviewShortcutTitle)
        }

        @Test
        func sendsWithoutChangingComposer() async {
            let service = TestChatService(mode: .staleRollout)
            let settings = AppSettings()
            let workspace = Self.testWorkspace()
            settings.currentWorkspace = workspace
            var telemetryEvents: [UsageTelemetryEvent] = []
            let reviewMeetingID = UUID.v7()
            let context = ChatContext.meeting(
                id: reviewMeetingID,
                name: "Current meeting",
                calendarEvent: nil
            )
            let contextProvider = TestChatContextProvider(context: .meeting(
                id: reviewMeetingID,
                name: "Current meeting",
                calendarEvent: nil
            ))
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings,
                contextProvider: contextProvider,
                usageTelemetryReporter: { telemetryEvents.append($0) }
            )
            let meeting = Self.meetingReference(name: "Keep reference")
            let attachment = ChatImageAttachment(data: Data([0x01]), mimeType: "image/png")
            session.updateAvailableMeetings([meeting], catalogWorkspaceID: workspace.id)
            session.addMeetingReference(meeting)
            session.composer.attachedImages = [attachment]
            session.composer.draft = "Keep draft"

            session.sendMeetingReviewShortcut()
            #expect(await pollUntil { !session.turnControl.isGenerating })

            #expect(await service.sentTextBlocks == [ChatPromptCodec.encodeTextBlocks(
                text: ChatMeetingReviewShortcut.prompt,
                context: context
            )])
            #expect(session.composer.draft == "Keep draft")
            #expect(session.composer.selectedMeetingReferenceIDs == [meeting.id])
            #expect(session.composer.attachedImages == [attachment])
            #expect(contextProvider.requestCount == 1)
            #expect(telemetryEvents == [.aiChatPromptSubmitted])
        }

        @Test
        func retryResolvesTheCurrentMeetingContextAgain() async {
            let service = TestChatService(mode: .failThenComplete)
            let settings = AppSettings()
            let workspace = Self.testWorkspace()
            settings.currentWorkspace = workspace
            let contextProvider = TestChatContextProvider(context: .meeting(
                id: .v7(),
                name: "Meeting selected after the click",
                calendarEvent: nil
            ))
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings,
                contextProvider: contextProvider
            )
            let prompt = ChatPromptCodec.encodeTextBlocks(
                text: ChatMeetingReviewShortcut.prompt,
                context: contextProvider.context
            )

            session.sendMeetingReviewShortcut()
            #expect(await pollUntil { !session.turnControl.isGenerating })
            session.retry()
            #expect(await pollUntil { await service.sentTextBlocks.count == 2 && !session.turnControl.isGenerating })

            #expect(await service.sentTextBlocks == [prompt, prompt])
            #expect(contextProvider.requestCount == 2)
        }

        @Test
        func requiresCurrentAccountAndIdleSession() async {
            let service = TestChatService(mode: .block)
            let settings = AppSettings()
            let boundWorkspace = Self.testWorkspace()
            settings.currentWorkspace = boundWorkspace
            var telemetryEvents: [UsageTelemetryEvent] = []
            let session = ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings,
                usageTelemetryReporter: { telemetryEvents.append($0) }
            )

            session.turnControl.isTurnCleanupPending = true
            session.sendMeetingReviewShortcut()
            #expect(!session.turnControl.isGenerating)
            #expect(await service.sentTextBlocks.isEmpty)
            session.turnControl.isTurnCleanupPending = false

            settings.currentWorkspace = boundWorkspace
            session.sendMeetingReviewShortcut()
            #expect(await pollUntil { await service.sentTextBlocks.count == 1 })
            session.sendMeetingReviewShortcut()

            #expect(await service.sentTextBlocks.count == 1)
            #expect(telemetryEvents == [.aiChatPromptSubmitted])
            session.stop()
            #expect(await pollUntil { !session.turnControl.isGenerating })
        }

        @Test
        func unavailableWhileAHistoryThreadIsRestoring() async {
            let service = TestChatService(mode: .staleRollout)
            let settings = AppSettings()
            let workspace = Self.testWorkspace()
            settings.currentWorkspace = workspace
            let session = ChatSessionController(
                backendThreadID: "history-thread",
                modelID: "default-model",
                effort: "medium",
                service: service,
                settings: settings
            )

            #expect(session.timeline.messages.isEmpty)
            #expect(!session.showsMeetingReviewShortcut)
            #expect(!session.canSendMeetingReviewShortcut)

            session.sendMeetingReviewShortcut()

            #expect(await service.sentTextBlocks.isEmpty)
        }

        private static func testWorkspace() -> WorkspaceRecord {
            WorkspaceRecord(
                id: .v7(),
                path: "/tmp/chat-meeting-review-shortcut-test-workspace",
                name: "Meeting Review Shortcut Test",
                createdAt: .now,
                lastOpenedAt: .now
            )
        }

        private static func meetingReference(name: String) -> ChatMeetingReference {
            ChatMeetingReference(id: .v7(), name: name, recordingStartedAt: .now)
        }
    }
#endif
