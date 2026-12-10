import CoreGraphics
import DahliaStorage
import Foundation
import GRDB
@testable import DahliaAI
@testable import DahliaDomain
@testable import DahliaFoundation
@testable import DahliaMCPServerLib
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor

    struct MeetingSummaryUpdateTests {
        @Test(.timeLimit(.minutes(1)))
        func helperSummaryRenameUpdatesTheOpenCanvasTitle() async throws {
            let fixture = try Fixture()
            let model = MeetingCanvasModel()
            model.show(meetingID: fixture.firstMeetingID, store: MeetingCanvasPresentationStore(database: fixture.manager.dbQueue))
            #expect(await pollUntil { model.isLoaded })
            let center = DistributedNotificationCenter.default()
            let (notifications, continuation) = AsyncStream<Void>.makeStream()
            let observer = center.addObserver(
                forName: DahliaMeetingCanvasChangeNotification.name(meetingID: fixture.firstMeetingID), object: nil, queue: nil
            ) { _ in continuation.yield() }
            defer {
                center.removeObserver(observer)
                continuation.finish()
            }
            var iterator = notifications.makeAsyncIterator()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let version = try #require(store.meeting(id: fixture.firstMeetingID).summaryVersion)
            _ = try store.updateMeetingSummary(
                meetingID: fixture.firstMeetingID, expectedDocumentVersion: version,
                document: Self.document(title: "Renamed by helper", body: "Updated")
            )
            #expect(await iterator.next() != nil)
            #expect(await pollUntil { model.meetingName == "Renamed by helper" })
        }

        @Test
        func editingSummaryClearsGenerationButUnchangedSavePreservesIt() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            var original = Self.document(title: "Generated", body: "Original")
            original.metadata = .init(
                generatedBy: "server",
                inputTypes: ["transcript"],
                detailLevel: "standard",
                outputLanguage: "ja",
                request: .init(model: "model", reasoning: .init(effort: "high"))
            )
            let json = try original.databaseJSONString()
            try fixture.manager.dbQueue.write { db in
                try db.execute(sql: "UPDATE summary_bodies SET document = ? WHERE meetingId = ?", arguments: [json, fixture.firstMeetingID])
            }
            let version = try #require(store.meeting(id: fixture.firstMeetingID).summaryVersion)
            let unchanged = try store.updateMeetingSummary(meetingID: fixture.firstMeetingID, expectedDocumentVersion: version, document: original)
            #expect(!unchanged.changed)
            #expect(try SummaryDocument.decode(databaseJSON: fixture.storedDocument(meetingID: fixture.firstMeetingID)).metadata != nil)
            original.title = "Edited"
            _ = try store.updateMeetingSummary(meetingID: fixture.firstMeetingID, expectedDocumentVersion: version, document: original)
            #expect(try SummaryDocument.decode(databaseJSON: fixture.storedDocument(meetingID: fixture.firstMeetingID)).metadata == nil)
        }

        @Test
        func updatesSummaryWithoutALocalExportFolder() throws {
            let fixture = try Fixture()
            try fixture.manager.dbQueue.write { db in
                try db.execute(sql: "UPDATE workspaces SET path = NULL WHERE id = ?", arguments: [fixture.primaryWorkspaceID])
            }
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let version = try #require(store.meeting(id: fixture.firstMeetingID).summaryVersion)

            let result = try store.updateMeetingSummary(
                meetingID: fixture.firstMeetingID,
                expectedDocumentVersion: version,
                document: Self.document(title: "Database only", body: "No export folder")
            )

            #expect(result.changed)
            #expect(result.workspaceExport == .notExported)
        }

        @Test
        func replacesDocumentAndPropagatesMeetingMetadata() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let before = try store.meeting(id: fixture.firstMeetingID)
            let version = try #require(before.summaryVersion)
            let corrected = Self.document(title: "Corrected planning title", body: "Tanaka approved the plan")

            let result = try store.updateMeetingSummary(
                meetingID: fixture.firstMeetingID,
                expectedDocumentVersion: version,
                document: corrected
            )

            #expect(result.changed)
            #expect(result.title == "Corrected planning title")
            #expect(result.description == "One line description")
            #expect(result.workspaceExport == .notExported)
            #expect(result.staleExports.isEmpty)

            let stored = try fixture.manager.dbQueue.read { db in
                try Row.fetchOne(
                    db,
                    sql: """
                    SELECT summaries.title AS summaryTitle, summary_bodies.document AS document,
                           summaries.createdAt AS summaryCreatedAt,
                           meetings.name AS meetingName, meetings.description AS meetingDescription
                    FROM summaries JOIN summary_bodies ON summary_bodies.meetingId = summaries.meetingId JOIN meetings ON meetings.id = summaries.meetingId
                    WHERE summaries.meetingId = ?
                    """,
                    arguments: [fixture.firstMeetingID]
                )
            }
            let row = try #require(stored)
            let document: String = row["document"]
            let summaryTitle: String = row["summaryTitle"]
            let meetingName: String = row["meetingName"]
            let meetingDescription: String? = row["meetingDescription"]
            let summaryCreatedAt: Date = row["summaryCreatedAt"]
            #expect(try document == (corrected.databaseJSONString()))
            #expect(summaryTitle == "Corrected planning title")
            #expect(meetingName == "Corrected planning title")
            #expect(meetingDescription == "One line description")
            // 生成日時は再生成でも維持される値なので、更新でも動かさない。
            #expect(summaryCreatedAt == Date(timeIntervalSince1970: 1_800_000_000))

            let reloadedVersion = try #require(store.meeting(id: fixture.firstMeetingID).summaryVersion)
            #expect(result.summaryVersion == reloadedVersion)
        }

        @Test
        func blankDocumentMetadataClearsMeetingMetadata() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let version = try #require(store.meeting(id: fixture.firstMeetingID).summaryVersion)
            var corrected = Self.document(title: "   ", body: "Corrected body")
            corrected.description = "\n"

            let result = try store.updateMeetingSummary(
                meetingID: fixture.firstMeetingID,
                expectedDocumentVersion: version,
                document: corrected
            )

            #expect(result.title.isEmpty)
            #expect(result.description.isEmpty)
            let metadata = try fixture.manager.dbQueue.read { db in
                try Row.fetchOne(
                    db,
                    sql: "SELECT name, description FROM meetings WHERE id = ?",
                    arguments: [fixture.firstMeetingID]
                )
            }
            let row = try #require(metadata)
            let name: String = row["name"]
            let description: String? = row["description"]
            #expect(name.isEmpty)
            #expect(description?.isEmpty == true)
        }

        @Test
        func addsDocumentTagsWithoutRemovingExistingTags() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            try fixture.manager.dbQueue.write { db in
                try db.execute(sql: "INSERT INTO tags (name, colorHex, createdAt) VALUES ('manual', '#123456', ?)", arguments: [Date()])
                try db.execute(
                    sql: "INSERT INTO meeting_tags (meetingId, tagId) VALUES (?, ?)",
                    arguments: [fixture.firstMeetingID, db.lastInsertedRowID]
                )
            }
            let version = try #require(store.meeting(id: fixture.firstMeetingID).summaryVersion)
            var document = Self.document(title: "Tagged", body: "Body")
            document.tags = ["release"]

            _ = try store.updateMeetingSummary(
                meetingID: fixture.firstMeetingID,
                expectedDocumentVersion: version,
                document: document
            )

            let names = try fixture.manager.dbQueue.read { db in
                try String.fetchAll(
                    db,
                    sql: """
                    SELECT tags.name FROM tags
                    JOIN meeting_tags ON meeting_tags.tagId = tags.id
                    WHERE meeting_tags.meetingId = ? ORDER BY tags.name
                    """,
                    arguments: [fixture.firstMeetingID]
                )
            }
            #expect(names == ["launch-tag", "manual", "release"])
        }

        @Test
        func rewritesExportedWorkspaceMarkdownInPlace() throws {
            let fixture = try Fixture()
            let relativePath = "Acme/2027-01-01-AI-planning-title.md"
            let fileURL = fixture.primaryWorkspaceURL.appending(path: relativePath)
            try Data("stale contents".utf8).write(to: fileURL)
            try fixture.insertWorkspaceExport(meetingID: fixture.firstMeetingID, relativePath: relativePath)

            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let version = try #require(store.meeting(id: fixture.firstMeetingID).summaryVersion)
            let corrected = Self.document(title: "Corrected planning title", body: "Tanaka approved the plan")

            let result = try store.updateMeetingSummary(
                meetingID: fixture.firstMeetingID,
                expectedDocumentVersion: version,
                document: corrected
            )

            #expect(result.workspaceExport == .updated)
            let written = try String(contentsOf: fileURL, encoding: .utf8)
            #expect(written.contains("Tanaka approved the plan"))
            #expect(written.contains("title: \"Corrected planning title\""))
            // タイトルが変わってもファイル名は変えない。Obsidian のリンクを壊さないため。
            #expect(FileManager.default.fileExists(atPath: fileURL.path))
            let storedURL = try fixture.manager.dbQueue.read { db in
                try String.fetchOne(
                    db,
                    sql: "SELECT url FROM summary_exports WHERE meetingId = ? AND type = 'vault'",
                    arguments: [fixture.firstMeetingID]
                )
            }
            #expect(storedURL == "vault:///\(relativePath)")
        }

        @Test(arguments: [false, true], [false, true])
        func workspaceSummaryMaterializesUnviewedCrops(failsWritingImage: Bool, applicationExport: Bool) async throws {
            let fixture = try Fixture()
            let relativePath = "Acme/cropped.md"
            let markdownURL = fixture.primaryWorkspaceURL.appending(path: relativePath)
            let previousContents = Data("previous summary".utf8)
            try previousContents.write(to: markdownURL)
            try fixture.insertWorkspaceExport(meetingID: fixture.firstMeetingID, relativePath: relativePath)
            let directory = fixture.databaseURL.deletingLastPathComponent().appending(path: "FileStore")
            let files = try ScreenshotFileStore(directory: directory)
            let context = try #require(CGContext(
                data: nil, width: 16, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            let image = try #require(context.makeImage())
            let bytes = try #require(ImageEncoder.encodeJPEG(image))
            let crop = try #require(ScreenshotCropRect(x: 0.25, y: 0, width: 0.5, height: 1))
            var screenshot = try #require(await fixture.manager.dbQueue.read { try MeetingScreenshotRecord.fetchOne($0, key: fixture.firstScreenshotID) })
            let source = ScreenshotRemoteReference(
                origin: "", accountConnectionId: nil, fileId: screenshot.originalFileId,
                contentHash: ScreenshotRemoteReference.digest(bytes)
            )
            try files.write(.init(data: bytes, mimeType: "image/jpeg", variant: .original), source: source, required: true)
            screenshot.imageData = nil
            screenshot.localReference = try source.jsonString()
            screenshot.contentHash = source.contentHash
            screenshot.cropRect = crop
            try await fixture.manager.dbQueue.write { [screenshot] db in
                try db.execute(sql: "DELETE FROM file_migration_content WHERE fileId = ?", arguments: [screenshot.originalFileId])
                try screenshot.update(db)
                try db.execute(
                    sql: "UPDATE files SET localReference = ?, checksum = ? WHERE id = ?",
                    arguments: [screenshot.localReference, "SHA-256:" + source.contentHash, screenshot.originalFileId]
                )
            }
            let croppedURL = directory.appending(path: source.cacheKey(variant: .cropped))
            #expect(!FileManager.default.fileExists(atPath: croppedURL.path))
            if failsWritingImage {
                let parent = croppedURL.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: parent.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data([0]).write(to: parent)
            }
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let document = Self.richDocument(screenshotID: fixture.firstScreenshotID)
            if applicationExport {
                try fixture.replaceSummaryDocument(meetingID: fixture.firstMeetingID, document: document)
            }
            let originalDocument = try fixture.storedDocument(meetingID: fixture.firstMeetingID)
            let provider = ScreenshotContentProvider(database: fixture.manager.dbQueue, cache: files)
            func export(_ edited: SummaryDocument) async throws {
                if applicationExport {
                    try fixture.replaceSummaryDocument(meetingID: fixture.firstMeetingID, document: edited)
                    let result = try await WorkspaceSummaryExportService.exportSummary(.init(
                        workspaceURL: fixture.primaryWorkspaceURL, workspaceID: fixture.primaryWorkspaceID,
                        meetingID: fixture.firstMeetingID, dbQueue: fixture.manager.dbQueue, document: edited,
                        summaryFileName: "cropped.md",
                        isAlreadyPersisted: true
                    ), contentProvider: provider)
                    #expect(result?.fileURL == markdownURL)
                } else {
                    let currentVersion = try #require(store.meeting(id: fixture.firstMeetingID).summaryVersion)
                    let result = try store.updateMeetingSummary(
                        meetingID: fixture.firstMeetingID, expectedDocumentVersion: currentVersion, document: edited
                    )
                    #expect(result.workspaceExport == .updated)
                }
            }
            if failsWritingImage {
                await #expect(throws: (any Error).self) {
                    try await export(document)
                }
                #expect(try Data(contentsOf: markdownURL) == previousContents)
                #expect(try fixture.storedDocument(meetingID: fixture.firstMeetingID) == originalDocument)
            } else {
                for (title, updatedCrop) in [("First crop", crop), ("Reset crop", nil), ("Rebuilt crop", crop)] {
                    var edited = document
                    edited.title = title
                    let current = try #require(await fixture.manager.dbQueue.read {
                        try MeetingScreenshotRecord.fetchOne($0, key: fixture.firstScreenshotID)
                    })
                    _ = try await ScreenshotWriteStore(database: fixture.manager.dbQueue).updateCrop(of: current, to: updatedCrop)
                    try await export(edited)
                    let expectedURL = directory.appending(path: source.cacheKey(variant: updatedCrop == nil ? .original : .cropped))
                    let unexpectedURL = directory.appending(path: source.cacheKey(variant: updatedCrop == nil ? .cropped : .original))
                    let markdown = try String(contentsOf: markdownURL, encoding: .utf8)
                    #expect(markdown.contains(expectedURL.absoluteString))
                    #expect(!markdown.contains(unexpectedURL.absoluteString))
                    let size = try #require(ImageEncoder.pixelSize(of: Data(contentsOf: expectedURL)))
                    #expect(size.width == (updatedCrop == nil ? 16 : 8) && size.height == 8)
                    #expect(try files.read(source, variant: .original)?.data == bytes)
                    if updatedCrop != nil { try FileManager.default.removeItem(at: croppedURL) }
                }
            }
        }

        @Test(arguments: [false, true])
        func helperTextEditWithMissingScreenshotOriginal(cropped: Bool) async throws {
            let fixture = try Fixture()
            let relativePath = "Acme/missing-image.md"
            let markdownURL = fixture.primaryWorkspaceURL.appending(path: relativePath)
            let previousContents = Data("previous summary".utf8)
            try previousContents.write(to: markdownURL)
            try fixture.insertWorkspaceExport(meetingID: fixture.firstMeetingID, relativePath: relativePath)
            var screenshot = try #require(await fixture.manager.dbQueue.read { try MeetingScreenshotRecord.fetchOne($0, key: fixture.firstScreenshotID) })
            let source = ScreenshotRemoteReference(
                origin: "", accountConnectionId: nil, fileId: screenshot.originalFileId,
                contentHash: ScreenshotRemoteReference.digest(Data([1]))
            )
            screenshot.imageData = nil
            screenshot.localReference = try source.jsonString()
            screenshot.contentHash = source.contentHash
            screenshot.cropRect = cropped ? ScreenshotCropRect(x: 0.25, y: 0, width: 0.5, height: 1) : nil
            try await fixture.manager.dbQueue.write { [screenshot] db in
                try db.execute(sql: "DELETE FROM file_migration_content WHERE fileId = ?", arguments: [screenshot.originalFileId])
                try screenshot.update(db)
                try db.execute(
                    sql: "UPDATE files SET localReference = ?, checksum = ? WHERE id = ?",
                    arguments: [screenshot.localReference, "SHA-256:" + source.contentHash, screenshot.originalFileId]
                )
            }
            let original = Self.richDocument(screenshotID: fixture.firstScreenshotID)
            try fixture.replaceSummaryDocument(meetingID: fixture.firstMeetingID, document: original)
            let originalJSON = try fixture.storedDocument(meetingID: fixture.firstMeetingID)
            var edited = original
            edited.title = "Corrected title"
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let version = try #require(store.meeting(id: fixture.firstMeetingID).summaryVersion)
            if cropped {
                #expect(throws: (any Error).self) {
                    try store.updateMeetingSummary(meetingID: fixture.firstMeetingID, expectedDocumentVersion: version, document: edited)
                }
                #expect(try fixture.storedDocument(meetingID: fixture.firstMeetingID) == originalJSON)
                #expect(try Data(contentsOf: markdownURL) == previousContents)
            } else {
                let result = try store.updateMeetingSummary(meetingID: fixture.firstMeetingID, expectedDocumentVersion: version, document: edited)
                #expect(result.workspaceExport == .updated)
                #expect(try fixture.storedDocument(meetingID: fixture.firstMeetingID).contains("Corrected title"))
                let markdown = try String(contentsOf: markdownURL, encoding: .utf8)
                #expect(markdown.contains("Corrected title"))
                #expect(markdown.contains(source.cacheKey(variant: .original)))
            }
        }

        @Test
        func rendersTheSameMarkdownAsTheApplicationExportPath() throws {
            let fixture = try Fixture()
            let relativePath = "Acme/2027-01-01-AI-planning-title.md"
            let fileURL = fixture.primaryWorkspaceURL.appending(path: relativePath)
            try Data("stale".utf8).write(to: fileURL)
            try fixture.insertWorkspaceExport(meetingID: fixture.firstMeetingID, relativePath: relativePath)

            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let version = try #require(store.meeting(id: fixture.firstMeetingID).summaryVersion)
            var document = Self.document(title: "Screenshot summary", body: "Body")
            document.sections[0].blocks.append(.image(screenshotId: fixture.firstScreenshotID, caption: "Shot"))

            _ = try store.updateMeetingSummary(
                meetingID: fixture.firstMeetingID,
                expectedDocumentVersion: version,
                document: document
            )

            let screenshots = try fixture.manager.dbQueue.read { db in
                try MeetingScreenshotRecord
                    .filter(Column("meetingId") == fixture.firstMeetingID)
                    .fetchAll(db)
            }
            let expected = ObsidianMarkdownSummaryRenderer.render(
                document: document,
                context: SummaryRenderContext(
                    meetingId: fixture.firstMeetingID,
                    createdAt: Date(timeIntervalSince1970: 1_800_000_000),
                    screenshots: screenshots
                )
            ).markdown

            let written = try String(contentsOf: fileURL, encoding: .utf8)
            #expect(written == expected)
        }

        @Test
        func reportsFileMissingWhenTheExportedMarkdownIsGone() throws {
            let fixture = try Fixture()
            try fixture.insertWorkspaceExport(meetingID: fixture.firstMeetingID, relativePath: "Acme/absent.md")
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let version = try #require(store.meeting(id: fixture.firstMeetingID).summaryVersion)

            let result = try store.updateMeetingSummary(
                meetingID: fixture.firstMeetingID,
                expectedDocumentVersion: version,
                document: Self.document(title: "Still stored", body: "Body")
            )

            #expect(result.workspaceExport == .fileMissing)
            #expect(result.changed)
        }

        @Test
        func reportsGoogleDocsExportAsStale() throws {
            let fixture = try Fixture()
            try fixture.manager.dbQueue.write { db in
                try db.execute(
                    sql: """
                    INSERT INTO summary_exports (meetingId, type, url, createdAt, updatedAt)
                    VALUES (?, 'google_docs', 'https://docs.google.com/document/d/abc/edit', ?, ?)
                    """,
                    arguments: [fixture.firstMeetingID, Date(), Date()]
                )
            }
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let version = try #require(store.meeting(id: fixture.firstMeetingID).summaryVersion)

            let result = try store.updateMeetingSummary(
                meetingID: fixture.firstMeetingID,
                expectedDocumentVersion: version,
                document: Self.document(title: "Corrected", body: "Body")
            )

            #expect(result.staleExports == ["google_docs"])
        }

        @Test
        func includesExportCreatedBetweenPlanningAndCommitInStaleExports() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let version = try #require(store.meeting(id: fixture.firstMeetingID).summaryVersion)
            let plan = try store.readAccess.read { db in
                try store.makeSummaryUpdatePlan(
                    meetingID: fixture.firstMeetingID,
                    expectedDocumentVersion: version,
                    document: Self.document(title: "Corrected", body: "Corrected body"),
                    workspaceURL: fixture.primaryWorkspaceURL,
                    in: db
                )
            }
            guard case let .apply(update) = plan else {
                Issue.record("Expected the changed document to produce an update plan")
                return
            }
            try fixture.manager.dbQueue.write { db in
                try db.execute(
                    sql: """
                    INSERT INTO summary_exports (meetingId, type, url, createdAt, updatedAt)
                    VALUES (?, 'google_docs', 'https://docs.google.com/document/d/late/edit', ?, ?)
                    """,
                    arguments: [fixture.firstMeetingID, Date(), Date()]
                )
            }

            let result = try store.applySummaryUpdate(update)

            #expect(result.staleExports == ["google_docs"])
        }

        @Test
        func rejectsStaleDocumentVersionWithoutChangingAnything() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let original = try fixture.storedDocument(meetingID: fixture.firstMeetingID)

            #expect(throws: MeetingAccessError.summaryVersionConflict) {
                try store.updateMeetingSummary(
                    meetingID: fixture.firstMeetingID,
                    expectedDocumentVersion: "0000",
                    document: Self.document(title: "Never applied", body: "Body")
                )
            }
            let after = try fixture.storedDocument(meetingID: fixture.firstMeetingID)
            #expect(after == original)
        }

        @Test
        func rejectsDocumentChangedBetweenPlanningAndCommitAndRestoresWorkspaceFile() throws {
            let fixture = try Fixture()
            let relativePath = "Acme/2027-01-01-AI-planning-title.md"
            let fileURL = fixture.primaryWorkspaceURL.appending(path: relativePath)
            let originalFileContents = Data("original workspace contents".utf8)
            try originalFileContents.write(to: fileURL)
            try fixture.insertWorkspaceExport(meetingID: fixture.firstMeetingID, relativePath: relativePath)

            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let version = try #require(store.meeting(id: fixture.firstMeetingID).summaryVersion)
            let corrected = Self.document(title: "Corrected", body: "Planned correction")
            let plan = try store.readAccess.read { db in
                try store.makeSummaryUpdatePlan(
                    meetingID: fixture.firstMeetingID,
                    expectedDocumentVersion: version,
                    document: corrected,
                    workspaceURL: fixture.primaryWorkspaceURL,
                    in: db
                )
            }
            guard case let .apply(update) = plan else {
                Issue.record("Expected the changed document to produce an update plan")
                return
            }

            let regenerated = Self.document(title: "Regenerated", body: "Newly generated summary")
            try fixture.replaceSummaryDocument(meetingID: fixture.firstMeetingID, document: regenerated)
            let regeneratedJSON = try regenerated.databaseJSONString()

            #expect(throws: MeetingAccessError.summaryVersionConflict) {
                try store.applySummaryUpdate(update)
            }
            #expect(try fixture.storedDocument(meetingID: fixture.firstMeetingID) == regeneratedJSON)
            #expect(try Data(contentsOf: fileURL) == originalFileContents)
        }

        @Test
        func returnsUnchangedWhenTheDocumentIsIdentical() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let detail = try store.meeting(id: fixture.firstMeetingID)
            let version = try #require(detail.summaryVersion)
            let stored = try fixture.storedDocument(meetingID: fixture.firstMeetingID)

            let result = try store.updateMeetingSummary(
                meetingID: fixture.firstMeetingID,
                expectedDocumentVersion: version,
                document: SummaryDocument.decode(databaseJSON: stored)
            )

            #expect(!result.changed)
            #expect(result.workspaceExport == .unchanged)
            #expect(result.summaryVersion == version)
            let after = try fixture.storedDocument(meetingID: fixture.firstMeetingID)
            #expect(after == stored)
        }

        @Test
        func rejectsScreenshotReferencesFromAnotherMeeting() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let version = try #require(store.meeting(id: fixture.firstMeetingID).summaryVersion)
            var document = Self.document(title: "Bad reference", body: "Body")
            document.sections[0].blocks.append(.image(screenshotId: fixture.otherWorkspaceScreenshotID, caption: "Shot"))

            #expect(throws: MeetingAccessError.summaryScreenshotNotFound) {
                try store.updateMeetingSummary(
                    meetingID: fixture.firstMeetingID,
                    expectedDocumentVersion: version,
                    document: document
                )
            }
        }

        @Test
        func rejectsInvalidTranscriptReferencesFromDirectStoreCallers() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let version = try #require(store.meeting(id: fixture.firstMeetingID).summaryVersion)
            var document = Self.document(title: "Bad reference", body: "Body")
            document.sections[0].blocks[0] = .paragraph(
                "Body",
                transcriptRef: TranscriptReference(time: "not-a-time")
            )

            #expect(throws: MeetingAccessError.self) {
                try store.updateMeetingSummary(
                    meetingID: fixture.firstMeetingID,
                    expectedDocumentVersion: version,
                    document: document
                )
            }
        }

        @Test
        func rejectsDuplicateBlockIDsAndUnsupportedSchemaVersions() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let version = try #require(store.meeting(id: fixture.firstMeetingID).summaryVersion)

            var duplicated = Self.document(title: "Duplicated", body: "Body")
            let block = duplicated.sections[0].blocks[0]
            duplicated.sections[0].blocks.append(SummaryBlock(id: block.id, content: .paragraph(SummaryText("Copy"))))
            #expect(throws: MeetingAccessError.self) {
                try store.updateMeetingSummary(
                    meetingID: fixture.firstMeetingID,
                    expectedDocumentVersion: version,
                    document: duplicated
                )
            }

            var legacySchema = Self.document(title: "Legacy", body: "Body")
            legacySchema.schemaVersion = 2
            #expect(throws: MeetingAccessError.self) {
                try store.updateMeetingSummary(
                    meetingID: fixture.firstMeetingID,
                    expectedDocumentVersion: version,
                    document: legacySchema
                )
            }
        }

        @Test
        func rejectsMeetingsWithoutSummariesAndFromOtherWorkspaces() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let document = Self.document(title: "Anything", body: "Body")

            #expect(throws: MeetingAccessError.summaryNotFound) {
                try store.updateMeetingSummary(
                    meetingID: fixture.secondMeetingID,
                    expectedDocumentVersion: "irrelevant",
                    document: document
                )
            }
            #expect(throws: MeetingAccessError.meetingNotFound) {
                try store.updateMeetingSummary(
                    meetingID: fixture.otherWorkspaceMeetingID,
                    expectedDocumentVersion: "irrelevant",
                    document: document
                )
            }
        }

        @Test
        func requiresWriteAccess() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID)
            let original = try fixture.storedDocument(meetingID: fixture.firstMeetingID)

            #expect(throws: MeetingAccessError.writeAccessRequired) {
                try store.updateMeetingSummary(
                    meetingID: fixture.firstMeetingID,
                    expectedDocumentVersion: "irrelevant",
                    document: Self.document(title: "Denied", body: "Body")
                )
            }
            let after = try fixture.storedDocument(meetingID: fixture.firstMeetingID)
            #expect(after == original)
        }

        // MARK: - Protocol surface

        @Test
        func toolIsPublishedOnlyWithWriteAccess() throws {
            let fixture = try Fixture()
            let writable = try Self.toolNames(fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true))
            let readOnly = try Self.toolNames(fixture.store(workspaceID: fixture.primaryWorkspaceID))

            #expect(writable.contains("update_meeting_summary"))
            #expect(!readOnly.contains("update_meeting_summary"))
        }

        @Test
        func readOnlyServerRejectsTheTool() throws {
            let fixture = try Fixture()
            let original = try fixture.storedDocument(meetingID: fixture.firstMeetingID)

            let readOnly = try Self.initializedServer(store: fixture.store(workspaceID: fixture.primaryWorkspaceID))
            let denied = try Self.json(readOnly.handleInternalTestLine(Self.updateRequest(id: 9, meetingID: fixture.firstMeetingID)))
            let deniedResult = try #require(denied["result"] as? [String: Any])
            #expect(deniedResult["isError"] as? Bool == true)

            let after = try fixture.storedDocument(meetingID: fixture.firstMeetingID)
            #expect(after == original)
        }

        @Test
        func rejectsMalformedToolDocumentsWithoutChangingTheSummary() throws {
            let fixture = try Fixture()
            let original = try fixture.storedDocument(meetingID: fixture.firstMeetingID)
            let server = try Self.initializedServer(
                store: fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            )
            let current = try Self.summaryDocumentFromMeeting(
                server: server,
                meetingID: fixture.firstMeetingID
            )

            var unknownRootKey = current.document
            unknownRootKey["unexpected"] = true
            var collidingAlias = current.document
            collidingAlias["schemaVersion"] = collidingAlias["schema_version"]
            let unknownBlockType = try Self.updatingFirstBlock(in: current.document) { block in
                block["type"] = "paragraf"
            }
            let missingBlockContent = try Self.updatingFirstBlock(in: current.document) { block in
                block.removeValue(forKey: "content")
            }
            let missingBlockID = try Self.updatingFirstBlock(in: current.document) { block in
                block.removeValue(forKey: "id")
            }
            let invalidBlockID = try Self.updatingFirstBlock(in: current.document) { block in
                block["id"] = "not-a-uuid"
            }
            let invalidTranscriptReference = try Self.updatingFirstBlock(in: current.document) { block in
                guard var content = block["content"] as? [String: Any] else { return }
                content["transcript_ref"] = "not-a-time"
                block["content"] = content
            }

            let malformedDocuments = [
                unknownRootKey,
                collidingAlias,
                unknownBlockType,
                missingBlockContent,
                missingBlockID,
                invalidBlockID,
                invalidTranscriptReference,
            ]
            for (index, document) in malformedDocuments.enumerated() {
                let line = try Self.summaryUpdateRequest(
                    id: 20 + index,
                    meetingID: fixture.firstMeetingID,
                    version: current.version,
                    document: document
                )
                let response = try Self.json(server.handleInternalTestLine(line))
                let error = try #require(response["error"] as? [String: Any])
                #expect(error["code"] as? Int == -32602)
            }

            #expect(try fixture.storedDocument(meetingID: fixture.firstMeetingID) == original)
        }

        @Test(arguments: [false, true])
        func publicSummaryUpdatePreservesScreenshots(edited: Bool) throws {
            let fixture = try Fixture()
            let screenshotIDs = try [
                #require(UUID(uuidString: "019AF123-ABCD-7ABC-8DEF-012345ABCDEF")),
                #require(UUID(uuidString: "019AF123-ABCD-7ABC-8DEF-FEDCBA543210")),
            ]
            try fixture.manager.dbQueue.write { db in
                for (old, new) in zip([fixture.firstScreenshotID, fixture.secondScreenshotID], screenshotIDs) {
                    try db.execute(sql: "UPDATE meeting_attachments SET id = ? WHERE id = ?", arguments: [new, old])
                }
            }
            var original = Self.richDocument(screenshotID: screenshotIDs[0])
            original.sections[0].blocks.append(.image(screenshotId: screenshotIDs[1], caption: "Second shot"))
            try fixture.replaceSummaryDocument(meetingID: fixture.firstMeetingID, document: original)
            let server = try Self.initializedServer(
                store: fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            )
            let meetingID = TypeID.encode(fixture.firstMeetingID, as: .meeting)
            let detail = try Self.json(server.handleLine("""
            {"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"get_meetings","arguments":{"meeting_ids":["\(
                meetingID
            )"],"summary_format":"structured"}}}
            """))
            let body = try #require((((detail["result"] as? [String: Any])?["structuredContent"] as? [String: Any])?["meetings"]
                    as? [[String: Any]])?.first)
            var document = try #require(body["structured_summary"] as? [String: Any])
            if edited { document["title"] = "Edited with screenshots" }
            let request: [String: Any] = try [
                "jsonrpc": "2.0", "id": 3, "method": "tools/call",
                "params": ["name": "update_meeting_summary", "arguments": [
                    "meeting_id": meetingID,
                    "expected_summary_version": #require(body["summary_version"] as? String),
                    "structured_summary": document,
                ]],
            ]
            let response = try Self.json(server.handleLine(String(decoding: JSONSerialization.data(withJSONObject: request), as: UTF8.self)))
            #expect(response["error"] == nil)
            let result = try #require((response["result"] as? [String: Any])?["structuredContent"] as? [String: Any])
            #expect(result["changed"] as? Bool == edited)
            var expected = original
            if edited { expected.title = "Edited with screenshots" }
            #expect(try SummaryDocument.decode(databaseJSON: fixture.storedDocument(meetingID: fixture.firstMeetingID)) == expected)
        }

        /// `get_meetings` が返した `structured_summary` をそのまま返送すると、保存内容がバイト単位で一致する。
        @Test(arguments: [false, true])
        func summaryDocumentRoundTripsThroughTheToolSurface(withMetadata: Bool) throws {
            let fixture = try Fixture()
            var rich = Self.richDocument(screenshotID: fixture.firstScreenshotID)
            if withMetadata {
                rich.metadata = try JSONDecoder().decode(SummaryMetadata.self, from: Data(#"""
                {"generatedBy":"server","inputTypes":["context","transcript"],"detailLevel":"detailed","outputLanguage":"ja",
                 "request":{"model":"requested","reasoning":{"effort":"medium","summary":"auto"}},
                 "response":{"id":"6143f645-e7e5-49ea-8c13-afbf2ab99aa8","model":"returned","created_at":123.5,
                   "reasoning":{"effort":"medium","summary":"auto"},
                   "usage":{"input_tokens":10,"output_tokens":5,"total_tokens":15,
                     "input_tokens_details":{"cached_tokens":2},"output_tokens_details":{"reasoning_tokens":3}}}}
                """#.utf8))
            }
            try fixture.replaceSummaryDocument(meetingID: fixture.firstMeetingID, document: rich)

            let server = try Self.initializedServer(
                store: fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            )
            let result = try Self.roundTripSummaryDocument(
                server: server,
                meetingID: fixture.firstMeetingID
            )

            #expect(result["changed"] as? Bool == false)
            let stored = try fixture.storedDocument(meetingID: fixture.firstMeetingID)
            #expect(try stored == (rich.databaseJSONString()))
            if withMetadata {
                let tools = try Self.json(server.handleInternalTestLine(#"{"jsonrpc":"2.0","id":3,"method":"tools/list"}"#))
                let definitions = try #require((tools["result"] as? [String: Any])?["tools"] as? [[String: Any]])
                var current = try Self.summaryDocumentFromMeeting(server: server, meetingID: fixture.firstMeetingID)
                let metadata = try #require(current.document["metadata"] as? [String: Any])
                let getMeetings = try #require(definitions.first { $0["name"] as? String == "get_meetings" })
                let update = try #require(definitions.first { $0["name"] as? String == "update_meeting_summary" })
                let meetingsSchema = (((getMeetings["outputSchema"] as? [String: Any])?["properties"] as? [String: Any])?["meetings"]
                    as? [String: Any])?["items"] as? [String: Any]
                for schema in try [#require(meetingsSchema), #require(update["inputSchema"] as? [String: Any])] {
                    let documentSchema = try #require((schema["properties"] as? [String: Any])?["structured_summary"] as? [String: Any])
                    #expect(!(documentSchema["required"] as? [String] ?? []).contains("metadata"))
                    let metadataSchema = try #require((documentSchema["properties"] as? [String: Any])?["metadata"] as? [String: Any])
                    try Self.assertMetadataMatchesSchema(metadata, schema: metadataSchema)
                }
                current.document["title"] = "Edited"
                let edit = try Self.summaryUpdateRequest(
                    id: 4, meetingID: fixture.firstMeetingID, version: current.version, document: current.document
                )
                let response = try Self.json(server.handleInternalTestLine(edit))
                #expect(response["error"] == nil)
                let edited = try SummaryDocument.decode(databaseJSON: fixture.storedDocument(meetingID: fixture.firstMeetingID))
                #expect(edited.title == "Edited")
                #expect(edited.metadata == nil)
            }
        }

        private static func assertMetadataMatchesSchema(_ value: [String: Any], schema: [String: Any]) throws {
            #expect(schema["type"] as? String == "object")
            #expect(schema["additionalProperties"] as? Bool == false)
            let properties = try #require(schema["properties"] as? [String: [String: Any]])
            let required = try #require(schema["required"] as? [String])
            #expect(Set(required).isSubset(of: value.keys))
            for (key, field) in value {
                let property = try #require(properties[key])
                switch property["type"] as? String {
                case "object":
                    try assertMetadataMatchesSchema(#require(field as? [String: Any]), schema: property)
                case "array":
                    #expect(field is [String])
                    #expect((property["items"] as? [String: Any])?["type"] as? String == "string")
                case "string": #expect(field is String)
                case "integer": #expect(field is Int)
                case "number": #expect(field is NSNumber)
                default: Issue.record("Unexpected metadata property type: \(key)")
                }
            }
        }

        @Test
        func legacyDocumentRoundTripIsUnchangedAndDoesNotRewriteWorkspaceFile() throws {
            let fixture = try Fixture()
            let document = Self.richDocument(screenshotID: fixture.firstScreenshotID)
            var legacyObject = try #require(
                JSONSerialization.jsonObject(with: Data(document.databaseJSONString().utf8)) as? [String: Any]
            )
            legacyObject.removeValue(forKey: "description")
            legacyObject.removeValue(forKey: "tags")
            legacyObject.removeValue(forKey: "actionItems")
            let legacyJSON = try String(
                decoding: JSONSerialization.data(withJSONObject: legacyObject, options: [.sortedKeys]),
                as: UTF8.self
            )
            try fixture.replaceSummaryDocument(meetingID: fixture.firstMeetingID, databaseJSON: legacyJSON)

            let relativePath = "Acme/legacy-summary.md"
            let fileURL = fixture.primaryWorkspaceURL.appending(path: relativePath)
            let originalContents = Data("legacy workspace contents".utf8)
            try originalContents.write(to: fileURL)
            let originalModificationDate = Date(timeIntervalSince1970: 1_700_000_000)
            try FileManager.default.setAttributes(
                [.modificationDate: originalModificationDate],
                ofItemAtPath: fileURL.path
            )
            try fixture.insertWorkspaceExport(meetingID: fixture.firstMeetingID, relativePath: relativePath)

            let server = try Self.initializedServer(
                store: fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            )
            let result = try Self.roundTripSummaryDocument(
                server: server,
                meetingID: fixture.firstMeetingID
            )

            #expect(result["changed"] as? Bool == false)
            #expect(try fixture.storedDocument(meetingID: fixture.firstMeetingID) == legacyJSON)
            #expect(try Data(contentsOf: fileURL) == originalContents)
            let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
            #expect(attributes[.modificationDate] as? Date == originalModificationDate)
        }

        @Test
        func unreadableWorkspaceFileIsNotRewritten() throws {
            let fixture = try Fixture()
            let relativePath = "Acme/unreadable-summary.md"
            let fileURL = fixture.primaryWorkspaceURL.appending(path: relativePath)
            let originalContents = Data("must remain unchanged".utf8)
            try originalContents.write(to: fileURL)
            try fixture.insertWorkspaceExport(meetingID: fixture.firstMeetingID, relativePath: relativePath)
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: fileURL.path)
            defer {
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            }

            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let version = try #require(store.meeting(id: fixture.firstMeetingID).summaryVersion)
            let corrected = Self.document(title: "Corrected", body: "Database-only update")
            let result = try store.updateMeetingSummary(
                meetingID: fixture.firstMeetingID,
                expectedDocumentVersion: version,
                document: corrected
            )

            #expect(result.changed)
            #expect(result.workspaceExport == .fileMissing)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            #expect(try Data(contentsOf: fileURL) == originalContents)
            #expect(try fixture.storedDocument(meetingID: fixture.firstMeetingID) == corrected.databaseJSONString())
        }

        @Test(arguments: [
            "6143f645-e7e5-49ea-8c13-afbf2ab99aa8",
            "6143F645-E7E5-49EA-8C13-AFBF2AB99AA8",
            "019a9bcd-1234-7abc-8def-123456789abc",
            "019A9BCD-1234-7ABC-8DEF-123456789ABC",
        ])
        func acceptsNewSectionAndBlockUUIDsRegardlessOfCaseOrVersion(id: String) throws {
            let fixture = try Fixture()
            let server = try Self.initializedServer(
                store: fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            )
            var current = try Self.summaryDocumentFromMeeting(server: server, meetingID: fixture.firstMeetingID)
            var sections = try #require(current.document["sections"] as? [[String: Any]])
            sections.append([
                "id": id,
                "heading": "Added section",
                "blocks": [["id": id, "type": "paragraph", "content": ["text": "Added body"]]],
            ])
            current.document["sections"] = sections
            let request = try Self.summaryUpdateRequest(
                id: 2, meetingID: fixture.firstMeetingID, version: current.version, document: current.document
            )
            let response = try Self.json(server.handleInternalTestLine(request))
            let result = try #require((response["result"] as? [String: Any])?["structuredContent"] as? [String: Any])
            #expect(result["changed"] as? Bool == true)
            let stored = try SummaryDocument.decode(databaseJSON: fixture.storedDocument(meetingID: fixture.firstMeetingID))
            #expect(stored.sections.count == sections.count)
            let section = try #require(stored.sections.last)
            #expect(section.id == UUID(uuidString: id))
            #expect(section.heading == "Added section")
            let block = try #require(section.blocks.first)
            #expect(block.id == UUID(uuidString: id))
            #expect(block.content == .paragraph(SummaryText("Added body")))
        }

        // MARK: - Helpers

        private static func document(title: String, body: String) -> SummaryDocument {
            SummaryDocument(
                title: title,
                description: "One line description",
                sections: [
                    SummarySection(
                        id: UUID(uuidString: "00000000-0000-4000-8000-000000000101")!,
                        heading: "Decision",
                        blocks: [
                            SummaryBlock(
                                id: UUID(uuidString: "00000000-0000-4000-8000-000000000201")!,
                                content: .paragraph(SummaryText(body))
                            ),
                        ]
                    ),
                ]
            )
        }

        private static func richDocument(screenshotID: UUID) -> SummaryDocument {
            SummaryDocument(
                title: "Rich",
                description: "Every block type",
                sections: [
                    SummarySection(
                        id: UUID(uuidString: "00000000-0000-4000-8000-000000000301")!,
                        heading: "All blocks",
                        blocks: [
                            .paragraph("Body", transcriptRef: TranscriptReference(time: "00:00:01")),
                            .bulletedList(items: ["Alpha", "Beta"]),
                            .numberedList(items: ["First"]),
                            .checklist(items: [.init(text: "Done", checked: true)]),
                            .quote("Quoted"),
                            .code(language: "swift", code: "let value = 1"),
                            .image(screenshotId: screenshotID, caption: "Shot"),
                            .heading(level: 4, text: "Details"),
                            .table(headers: ["Name"], rows: [["A"]]),
                        ]
                    ),
                ],
                tags: ["release"],
                actionItems: [SummaryActionItem(title: "Follow up", assignee: "Mina")]
            )
        }

        private static func toolNames(_ store: MeetingAccessStore) throws -> [String] {
            let server = try initializedServer(store: store)
            let tools = try json(server.handleInternalTestLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#))
            let definitions = ((tools["result"] as? [String: Any])?["tools"] as? [[String: Any]]) ?? []
            return definitions.compactMap { $0["name"] as? String }
        }

        private static func roundTripSummaryDocument(
            server: DahliaMCPServer,
            meetingID: UUID
        ) throws -> [String: Any] {
            let current = try summaryDocumentFromMeeting(server: server, meetingID: meetingID)
            let line = try summaryUpdateRequest(
                id: 2,
                meetingID: meetingID,
                version: current.version,
                document: current.document
            )
            let response = try json(server.handleInternalTestLine(line))
            return try #require((response["result"] as? [String: Any])?["structuredContent"] as? [String: Any])
        }

        private static func summaryDocumentFromMeeting(
            server: DahliaMCPServer,
            meetingID: UUID
        ) throws -> (document: [String: Any], version: String) {
            let detail = try json(server.handleInternalTestLine(#"""
            {"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"get_meetings","arguments":{"meeting_ids":["\#(meetingID
                .uuidString)"],"summary_format":"structured"}}}
            """#))
            let structured = try #require((((detail["result"] as? [String: Any])?["structuredContent"] as? [String: Any])?["meetings"]
                    as? [[String: Any]])?.first)
            let document = try #require(structured["structured_summary"] as? [String: Any])
            let version = try #require(structured["summary_version"] as? String)
            return (document, version)
        }

        private static func summaryUpdateRequest(
            id: Int,
            meetingID: UUID,
            version: String,
            document: [String: Any]
        ) throws -> String {
            let arguments: [String: Any] = [
                "meeting_id": meetingID.uuidString,
                "expected_summary_version": version,
                "structured_summary": document,
            ]
            let request: [String: Any] = [
                "jsonrpc": "2.0",
                "id": id,
                "method": "tools/call",
                "params": ["name": "update_meeting_summary", "arguments": arguments],
            ]
            return try String(decoding: JSONSerialization.data(withJSONObject: request), as: UTF8.self)
        }

        private static func updatingFirstBlock(
            in document: [String: Any],
            update: (inout [String: Any]) -> Void
        ) throws -> [String: Any] {
            var document = document
            var sections = try #require(document["sections"] as? [[String: Any]])
            var section = try #require(sections.first)
            var blocks = try #require(section["blocks"] as? [[String: Any]])
            var block = try #require(blocks.first)
            update(&block)
            blocks[0] = block
            section["blocks"] = blocks
            sections[0] = section
            document["sections"] = sections
            return document
        }

        private static func initializedServer(store: MeetingAccessStore) throws -> DahliaMCPServer {
            let server = DahliaMCPServer(store: store)
            _ = try json(server.handleInternalTestLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#))
            #expect(server.handleInternalTestLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
            return server
        }

        private static func updateRequest(id: Int, meetingID: UUID) -> String {
            """
            {"jsonrpc":"2.0","id":\(id),"method":"tools/call","params":{"name":"update_meeting_summary","arguments":\
            {"meeting_id":"\(meetingID.uuidString)","expected_summary_version":"x","structured_summary":\
            {"schema_version":3,"title":"Denied","sections":[]}}}}
            """
        }

        private static func json(_ line: String?) throws -> [String: Any] {
            let line = try #require(line)
            let value = try JSONSerialization.jsonObject(with: Data(line.utf8))
            return try #require(value as? [String: Any])
        }
    }
#endif
