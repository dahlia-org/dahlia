import DahliaStorage
import Foundation
import GRDB
@testable import DahliaDomain
@testable import DahliaFoundation
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct MeetingRepositorySummaryTests {

        @Test
        func generatedSummaryDoesNotManageLegacyActionItems() throws {
            let context = try makeRepositoryContext()
            let legacyActionItemId = UUID.v7()

            try context.manager.dbQueue.write { db in
                try db.execute(
                    sql: """
                    INSERT INTO action_items (id, meetingId, title, assignee, isCompleted)
                    VALUES (?, ?, ?, ?, ?)
                    """,
                    arguments: [legacyActionItemId, context.meeting.id, "Legacy task", "me", true]
                )
            }

            let document = SummaryDocument(
                title: "Weekly sync",
                description: "Planning and launch decisions",
                sections: [
                    SummarySection(id: UUID.v7(), heading: "Summary", blocks: [.paragraph("Summary body")]),
                ],
                tags: ["team"]
            )

            try MeetingWriteStore(database: context.repo).applyGeneratedSummary(
                toMeetingId: context.meeting.id,
                document: document,
                tags: ["team"]
            )

            let result = try context.manager.dbQueue.read { db in
                try Row.fetchAll(
                    db,
                    sql: "SELECT title, assignee, isCompleted FROM action_items WHERE meetingId = ?",
                    arguments: [context.meeting.id]
                )
            }
            let fetchedSummary = try MeetingReadStore(database: context.repo).fetchSummary(forMeetingId: context.meeting.id)
            let summary = try #require(fetchedSummary)

            #expect(try summary.loadDocument() == document)
            let meeting = try #require(try MeetingReadStore(database: context.repo).fetchMeeting(id: context.meeting.id))
            #expect(meeting.name == "Weekly sync")
            #expect(meeting.description == "Planning and launch decisions")
            #expect(result.count == 1)
            #expect(result.first?["title"] == "Legacy task")
            #expect(result.first?["assignee"] == "me")
            #expect(result.first?["isCompleted"] == true)
        }

        @Test
        func invalidSummaryDocumentThrows() {
            let record = SummaryContent(
                meetingId: UUID.v7(),
                title: "Invalid",
                document: "not-json",
                createdAt: .now
            )

            #expect(throws: DecodingError.self) {
                try record.loadDocument()
            }
        }

        @Test
        func regeneratingSummaryClearsStaleExportLocations() throws {
            let context = try makeRepositoryContext()
            let oldDocument = try SummaryDocument(title: "Old", sections: []).databaseJSONString()
            try MeetingWriteStore(database: context.repo).upsertSummary(
                SummaryContent(
                    meetingId: context.meeting.id,
                    title: "Old",
                    document: oldDocument,
                    createdAt: .now
                )
            )
            try MeetingWriteStore(database: context.repo).updateSummaryWorkspaceRelativePath(
                forMeetingId: context.meeting.id,
                relativePath: "Acme/Existing.md"
            )
            try context.manager.dbQueue.write { db in
                try SummaryExportRecord.setURL(
                    SummaryExportRecord.googleDocsURL(fileId: "old-google-file"),
                    meetingId: context.meeting.id,
                    type: .googleDocs,
                    in: db
                )
            }
            let document = SummaryDocument(
                title: "Updated",
                sections: [SummarySection(id: .v7(), heading: "Summary", blocks: [.paragraph("New body")])],
                tags: []
            )

            try MeetingWriteStore(database: context.repo).applyGeneratedSummary(
                toMeetingId: context.meeting.id,
                document: document,
                tags: []
            )

            #expect(try MeetingReadStore(database: context.repo).fetchSummaryExport(
                forMeetingId: context.meeting.id,
                type: .workspace
            ) == nil)
            #expect(try MeetingReadStore(database: context.repo).fetchSummaryExport(
                forMeetingId: context.meeting.id,
                type: .googleDocs
            ) == nil)
        }

        @Test
        func storesWorkspaceAndGoogleDocsExportsIndependently() throws {
            let context = try makeRepositoryContext()
            let document = try SummaryDocument(title: "Summary", sections: []).databaseJSONString()
            try MeetingWriteStore(database: context.repo).upsertSummary(
                SummaryContent(
                    meetingId: context.meeting.id,
                    title: "Summary",
                    document: document,
                    createdAt: .now
                )
            )

            try MeetingWriteStore(database: context.repo).updateSummaryWorkspaceRelativePath(
                forMeetingId: context.meeting.id,
                relativePath: "Acme/Summary.md"
            )
            try context.manager.dbQueue.write { db in
                try SummaryExportRecord.setURL(
                    SummaryExportRecord.googleDocsURL(fileId: "google-123"),
                    meetingId: context.meeting.id,
                    type: .googleDocs,
                    in: db
                )
            }

            let workspace = try MeetingReadStore(database: context.repo).fetchSummaryExport(
                forMeetingId: context.meeting.id,
                type: .workspace
            )
            let googleDocs = try MeetingReadStore(database: context.repo).fetchSummaryExport(
                forMeetingId: context.meeting.id,
                type: .googleDocs
            )

            #expect(workspace?.url == "vault:///Acme/Summary.md")
            #expect(workspace?.workspaceRelativePath == "Acme/Summary.md")
            #expect(googleDocs?.url == "https://docs.google.com/document/d/google-123/edit")

            try MeetingWriteStore(database: context.repo).updateSummaryWorkspaceRelativePath(
                forMeetingId: context.meeting.id,
                relativePath: nil
            )

            #expect(try MeetingReadStore(database: context.repo).fetchSummaryExport(
                forMeetingId: context.meeting.id,
                type: .workspace
            ) == nil)
            #expect(try MeetingReadStore(database: context.repo).fetchSummaryExport(
                forMeetingId: context.meeting.id,
                type: .googleDocs
            )?.googleDocumentID == "google-123")
        }

        @Test
        func regeneratingSummaryUpdatesMeetingMetadataAndKeepsNameForBlankTitle() throws {
            let context = try makeRepositoryContext()
            try MeetingWriteStore(database: context.repo).applyGeneratedSummary(
                toMeetingId: context.meeting.id,
                document: SummaryDocument(
                    title: "Renamed\nby AI",
                    description: "First description",
                    sections: []
                ),
                tags: []
            )
            try MeetingWriteStore(database: context.repo).applyGeneratedSummary(
                toMeetingId: context.meeting.id,
                document: SummaryDocument(
                    title: "  ",
                    description: "  ",
                    sections: []
                ),
                tags: []
            )

            let meeting = try #require(try MeetingReadStore(database: context.repo).fetchMeeting(id: context.meeting.id))
            #expect(meeting.name == "Renamed by AI")
            #expect(meeting.description == "First description")
        }

        @Test
        func deletingScreenshotsPreservesImagesReferencedBySummary() async throws {
            let context = try makeRepositoryContext()
            let referencedScreenshot = MeetingScreenshotRecord(
                id: .v7(),
                meetingId: context.meeting.id,
                capturedAt: .now,
                imageData: Data([0x89, 0x50, 0x4E, 0x47]),
                mimeType: "image/png"
            )
            let unreferencedScreenshot = MeetingScreenshotRecord(
                id: .v7(),
                meetingId: context.meeting.id,
                capturedAt: .now.addingTimeInterval(1),
                imageData: Data([0x89, 0x50, 0x4E, 0x47]),
                mimeType: "image/png"
            )
            try await context.manager.dbQueue.write { db in
                try referencedScreenshot.insertLegacyForTesting(db)
                try unreferencedScreenshot.insertLegacyForTesting(db)
            }
            let caption = SummaryText("Launch screen", transcriptRef: TranscriptReference(time: "00:00:42"))
            let document = SummaryDocument(
                title: "Summary",
                sections: [
                    SummarySection(
                        id: .v7(),
                        heading: "Launch",
                        blocks: [.image(screenshotId: referencedScreenshot.id, caption: caption)]
                    ),
                ]
            )
            try MeetingWriteStore(database: context.repo).applyGeneratedSummary(
                toMeetingId: context.meeting.id,
                document: document,
                tags: []
            )

            let deletedScreenshots = try await MeetingWriteStore(database: context.repo).deleteScreenshots(
                ids: [referencedScreenshot.id, unreferencedScreenshot.id],
                meetingId: context.meeting.id
            )

            #expect(deletedScreenshots.map(\.id) == [unreferencedScreenshot.id])
            #expect(try MeetingReadStore(database: context.repo).fetchScreenshots(forMeetingId: context.meeting.id)
                .map(\.id) == [referencedScreenshot.id])
            #expect(try MeetingReadStore(database: context.repo).fetchSummary(forMeetingId: context.meeting.id)?.loadDocument() == document)
        }

        @Test
        func summaryScreenshotsExcludeScreenshotsWithoutSharedMaterial() async throws {
            let context = try makeRepositoryContext()
            let screenshots = (0 ..< 3).map { index in
                MeetingScreenshotRecord(
                    id: .v7(),
                    meetingId: context.meeting.id,
                    capturedAt: .now.addingTimeInterval(Double(index)),
                    imageData: Data([0x89, 0x50, 0x4E, 0x47, UInt8(index)]),
                    mimeType: "image/png"
                )
            }
            try await context.manager.dbQueue.write { db in
                for screenshot in screenshots {
                    try screenshot.insertLegacyForTesting(db)
                }
                var file = try #require(try FileRecord.fetchOne(db, key: screenshots[1].originalFileId))
                file.metadata.informativeReason = "Only a camera view."
                try file.update(db)
            }

            #expect(try MeetingReadStore(database: context.repo).fetchSummaryScreenshots(forMeetingId: context.meeting.id).map(\.id) == [
                screenshots[0].id,
                screenshots[2].id,
            ])
            #expect(try MeetingReadStore(database: context.repo).fetchScreenshots(forMeetingId: context.meeting.id).map(\.id) == screenshots
                .map(\.id))
        }

        @Test
        func deletingUnreferencedScreenshotDoesNotChangeSummaryDocument() async throws {
            let context = try makeRepositoryContext()
            let screenshot = MeetingScreenshotRecord(
                id: .v7(),
                meetingId: context.meeting.id,
                capturedAt: .now,
                imageData: Data([0x89, 0x50, 0x4E, 0x47]),
                mimeType: "image/png"
            )
            try await context.manager.dbQueue.write { db in
                try screenshot.insertLegacyForTesting(db)
            }
            let document = SummaryDocument(
                title: "Summary",
                sections: [SummarySection(id: .v7(), heading: "Notes", blocks: [.paragraph("No screenshot reference")])]
            )
            try MeetingWriteStore(database: context.repo).upsertSummary(SummaryContent(
                meetingId: context.meeting.id,
                title: document.title,
                document: document.databaseJSONString(),
                createdAt: .now
            ))

            let deletedScreenshots = try await MeetingWriteStore(database: context.repo).deleteScreenshots(
                ids: [screenshot.id],
                meetingId: context.meeting.id
            )

            #expect(deletedScreenshots.map(\.id) == [screenshot.id])
            #expect(try MeetingReadStore(database: context.repo).fetchSummary(forMeetingId: context.meeting.id)?.loadDocument() == document)
        }

        private func makeRepositoryContext() throws -> RepositoryContext {
            let manager = try AppDatabaseManager(path: ":memory:")
            let repo = manager.dbQueue

            let workspace = WorkspaceRecord(
                id: .v7(),
                path: "/tmp/test-workspace",
                name: "Test Workspace",
                createdAt: Date(),
                lastOpenedAt: Date()
            )
            try WorkspaceStore(database: repo).insertWorkspace(workspace)

            let project = try ProjectStore(dbQueue: repo).createProject(
                workspaceId: workspace.id, parentProjectId: nil, name: "Acme", description: "", projectType: nil
            )

            let meeting = MeetingRecord(
                id: .v7(),
                workspaceId: workspace.id,
                projectId: project.id,
                name: "Weekly sync",
                createdAt: Date(),
                updatedAt: Date()
            )
            try manager.dbQueue.write { db in
                try meeting.insert(db)
            }

            return RepositoryContext(manager: manager, repo: repo, workspace: workspace, project: project, meeting: meeting)
        }

        private struct RepositoryContext {
            let manager: AppDatabaseManager
            let repo: any WriteDatabase
            let workspace: WorkspaceRecord
            let project: ProjectRecord
            let meeting: MeetingRecord
        }
    }
#endif
