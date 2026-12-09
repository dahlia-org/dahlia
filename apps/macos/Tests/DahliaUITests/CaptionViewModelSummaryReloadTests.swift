import DahliaAI
import DahliaStorage
import Foundation
import GRDB
@testable import DahliaDomain
@testable import DahliaFoundation
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    /// MCP ヘルパーのような別プロセスが `summaries` を書き換えたときの Summary タブ追従。
    @MainActor
    struct CaptionViewModelSummaryReloadTests {
        @Test
        func reloadPicksUpExternalSummaryChangesWithoutOverwritingTheNoteDraft() async throws {
            let context = try Self.makeContext()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            viewModel.details.loadMeeting(
                context.meetingID,
                dbQueue: context.manager.dbQueue,
                projectURL: nil,
                projectId: nil,
                workspaceURL: context.workspaceURL
            )
            #expect(await pollUntil { viewModel.summaries.currentSummaryDocument?.title == "Original title" })

            viewModel.notes.text = "Draft the user is still editing"
            try context.replaceSummary(title: "Corrected title", body: "Tanaka approved the plan")

            viewModel.summaries.reloadSummaryDocument()

            #expect(await pollUntil { viewModel.summaries.currentSummaryDocument?.title == "Corrected title" })
            #expect(viewModel.notes.text == "Draft the user is still editing")
        }

        @Test
        func reloadIsIgnoredWithoutALoadedMeeting() {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            viewModel.summaries.reloadSummaryDocument()
            #expect(viewModel.summaries.currentSummaryDocument == nil)
        }

        @Test
        func promotionUpdatesOnlyTheMatchingMeetingAndPreservesTheNoteDraft() async throws {
            let context = try Self.makeContext()
            defer { try? FileManager.default.removeItem(at: context.workspaceURL) }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            defer { viewModel.details.clearCurrentMeeting() }
            viewModel.details.loadMeeting(
                context.meetingID, dbQueue: context.manager.dbQueue, projectURL: nil, projectId: nil,
                workspaceURL: context.workspaceURL
            )
            #expect(await pollUntil { viewModel.summaries.currentSummaryDocument?.title == "Original title" })
            viewModel.notes.text = "Keep this draft"
            viewModel.summaries.currentSummaryGoogleFileId = "stale-export"
            viewModel.summaries.lastSummaryURL = context.workspaceURL.appending(path: "old.md")
            let promoted = SummaryDocument(title: "Promoted", sections: [])
            viewModel.summaries.applyPromotedSummary(promoted, meetingID: .v7())
            #expect(viewModel.summaries.currentSummaryDocument?.title == "Original title")
            viewModel.summaries.applyPromotedSummary(promoted, meetingID: context.meetingID)
            #expect(viewModel.summaries.currentSummaryDocument == promoted)
            #expect(viewModel.summaries.currentSummaryGoogleFileId == nil)
            #expect(viewModel.summaries.lastSummaryURL == nil)
            #expect(viewModel.notes.text == "Keep this draft")
        }

        // MARK: - Helpers

        private struct Context {
            let manager: AppDatabaseManager
            let meetingID: UUID
            let workspaceURL: URL

            func replaceSummary(title: String, body: String) throws {
                let document = try SummaryDocument(
                    title: title,
                    sections: [
                        SummarySection(id: .v7(), heading: "Summary", blocks: [.paragraph(body)]),
                    ]
                ).databaseJSONString()
                try manager.dbQueue.write { db in
                    try db.execute(
                        sql: "UPDATE summary_bodies SET document = ? WHERE meetingId = ?",
                        arguments: [document, meetingID]
                    )
                }
            }
        }

        private static func makeContext() throws -> Context {
            let manager = try AppDatabaseManager(path: ":memory:")
            let repo = manager.dbQueue
            let workspaceURL = URL.temporaryDirectory.appending(path: "dahlia-summary-reload-\(UUID.v7().uuidString)")
            try FileManager.default.createDirectory(at: workspaceURL, withIntermediateDirectories: true)

            let workspace = WorkspaceRecord(
                id: .v7(),
                path: workspaceURL.path,
                name: "Test Workspace",
                createdAt: Date(),
                lastOpenedAt: Date()
            )
            try WorkspaceStore(database: repo).insertWorkspace(workspace)
            let meeting = MeetingRecord(
                id: .v7(),
                workspaceId: workspace.id,
                projectId: nil,
                name: "Weekly sync",
                createdAt: Date(),
                updatedAt: Date()
            )
            let document = try SummaryDocument(
                title: "Original title",
                sections: [
                    SummarySection(id: .v7(), heading: "Summary", blocks: [.paragraph("Tanaka approved the plan")]),
                ]
            ).databaseJSONString()
            try manager.dbQueue.write { db in
                try meeting.insert(db)
                try SummaryContent(
                    meetingId: meeting.id,
                    title: "Original title",
                    document: document,
                    createdAt: Date()
                ).insert(db)
            }

            return Context(manager: manager, meetingID: meeting.id, workspaceURL: workspaceURL)
        }
    }
#endif
