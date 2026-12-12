import CoreServices
import DahliaStorage
import Foundation
import GRDB
@testable import DahliaDomain
@testable import DahliaFoundation
@testable import DahliaProviderAccounts
#if canImport(Testing)
    import Testing

    @MainActor
    struct WorkspaceSyncSummaryPathTests {
        @Test
        func markdownRenameUpdatesStoredSummaryPathWithoutReadingFrontmatter() throws {
            let context = try makeContext(projectName: "Project", summaryRelativePath: "Project/Original.md")
            defer { try? FileManager.default.removeItem(at: context.workspaceURL) }

            let originalURL = context.workspaceURL.appending(path: "Project/Original.md")
            let renamedURL = context.workspaceURL.appending(path: "Project/Renamed.md")
            try Data("Summary".utf8).write(to: originalURL, options: .atomic)
            try FileManager.default.moveItem(at: originalURL, to: renamedURL)

            let renameFlag = UInt32(kFSEventStreamEventFlagItemRenamed)
                | UInt32(kFSEventStreamEventFlagItemIsFile)
            context.syncService.handleEvents(
                paths: [originalURL.path, renamedURL.path],
                flags: [renameFlag, renameFlag]
            )

            let workspaceExport = try MeetingReadStore(database: context.repository).fetchSummaryExport(
                forMeetingId: context.meeting.id,
                type: .workspace
            )
            #expect(workspaceExport?.url == "vault:///Project/Renamed.md")
            #expect(workspaceExport?.workspaceRelativePath == "Project/Renamed.md")
        }

        @Test
        func multipleMarkdownRenamesNeverInventPathPairings() throws {
            let context = try makeContext(projectName: "Project", summaryRelativePath: "Project/First.md")
            defer { try? FileManager.default.removeItem(at: context.workspaceURL) }
            let second = try insertMeeting(
                project: context.project,
                summaryRelativePath: "Project/Second.md",
                repository: context.repository,
                database: context.database
            )
            let projectURL = context.workspaceURL.appending(path: "Project", directoryHint: .isDirectory)
            let firstOld = projectURL.appending(path: "First.md")
            let secondOld = projectURL.appending(path: "Second.md")
            let firstNew = projectURL.appending(path: "First Renamed.md")
            let secondNew = projectURL.appending(path: "Second Renamed.md")
            try Data("First".utf8).write(to: firstOld)
            try Data("Second".utf8).write(to: secondOld)
            try FileManager.default.moveItem(at: firstOld, to: firstNew)
            try FileManager.default.moveItem(at: secondOld, to: secondNew)

            let renameFlag = UInt32(kFSEventStreamEventFlagItemRenamed)
                | UInt32(kFSEventStreamEventFlagItemIsFile)
            context.syncService.handleEvents(
                paths: [firstOld.path, secondOld.path, firstNew.path, secondNew.path],
                flags: Array(repeating: renameFlag, count: 4)
            )

            #expect(try MeetingReadStore(database: context.repository).fetchSummaryWorkspaceRelativePath(forMeetingId: context.meeting.id) == nil)
            #expect(try MeetingReadStore(database: context.repository).fetchSummaryWorkspaceRelativePath(forMeetingId: second.id) == nil)
        }

        @Test
        func laterBatchProcessesAfterRetryExhaustion() throws {
            let context = try makeContext(
                projectName: "Project",
                summaryRelativePath: "Project/Original.md",
                maximumEventRetryAttempts: 0
            )
            defer { try? FileManager.default.removeItem(at: context.workspaceURL) }

            let originalURL = context.workspaceURL.appending(path: "Project/Original.md")
            let renamedURL = context.workspaceURL.appending(path: "Project/Renamed.md")
            try Data("Summary".utf8).write(to: originalURL, options: .atomic)
            try FileManager.default.moveItem(at: originalURL, to: renamedURL)
            try context.database.dbQueue.write { db in
                try db.execute(sql: """
                CREATE TRIGGER fail_summary_path_update
                BEFORE UPDATE ON summary_exports
                BEGIN
                    SELECT RAISE(ABORT, 'forced summary path failure');
                END
                """)
            }
            let renameFlag = UInt32(kFSEventStreamEventFlagItemRenamed)
                | UInt32(kFSEventStreamEventFlagItemIsFile)

            context.syncService.handleEvents(
                paths: [originalURL.path, renamedURL.path],
                flags: [renameFlag, renameFlag]
            )
            try context.database.dbQueue.write { db in
                try db.execute(sql: "DROP TRIGGER fail_summary_path_update")
            }
            context.syncService.handleEvents(
                paths: [originalURL.path, renamedURL.path],
                flags: [renameFlag, renameFlag]
            )

            #expect(try MeetingReadStore(database: context.repository)
                .fetchSummaryWorkspaceRelativePath(forMeetingId: context.meeting.id) == "Project/Renamed.md")
        }

        @Test
        func markdownRenameThroughParentSymlinkClearsUnsafeStoredPath() throws {
            let context = try makeContext(projectName: "Project", summaryRelativePath: "Project/Original.md")
            let originalURL = context.workspaceURL.appending(path: "Project/Original.md")
            let outsideDirectory = context.workspaceURL.deletingLastPathComponent()
                .appending(path: "Outside-\(UUID().uuidString)", directoryHint: .isDirectory)
            defer {
                try? FileManager.default.removeItem(at: context.workspaceURL)
                try? FileManager.default.removeItem(at: outsideDirectory)
            }
            let linkURL = context.workspaceURL.appending(path: "Link", directoryHint: .isDirectory)
            let unsafeURL = linkURL.appending(path: "Renamed.md")
            try FileManager.default.createDirectory(at: outsideDirectory, withIntermediateDirectories: false)
            try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: outsideDirectory)
            try Data("Summary".utf8).write(to: originalURL, options: .atomic)
            try FileManager.default.moveItem(
                at: originalURL,
                to: outsideDirectory.appending(path: "Renamed.md")
            )

            let renameFlag = UInt32(kFSEventStreamEventFlagItemRenamed)
                | UInt32(kFSEventStreamEventFlagItemIsFile)
            context.syncService.handleEvents(
                paths: [originalURL.path, unsafeURL.path],
                flags: [renameFlag, renameFlag]
            )

            #expect(try MeetingReadStore(database: context.repository).fetchSummaryWorkspaceRelativePath(forMeetingId: context.meeting.id) == nil)
            #expect(FileManager.default.fileExists(atPath: unsafeURL.path))
        }

        @Test
        func directoryRenameUpdatesOnlyStoredSummaryPath() throws {
            let context = try makeContext(projectName: "Original", summaryRelativePath: "Original/Summary.md")
            defer { try? FileManager.default.removeItem(at: context.workspaceURL) }

            let originalURL = context.workspaceURL.appending(path: "Original", directoryHint: .isDirectory)
            let renamedURL = context.workspaceURL.appending(path: "Renamed", directoryHint: .isDirectory)
            try FileManager.default.moveItem(at: originalURL, to: renamedURL)

            let renameFlag = UInt32(kFSEventStreamEventFlagItemRenamed)
                | UInt32(kFSEventStreamEventFlagItemIsDir)
            context.syncService.handleEvents(
                paths: [originalURL.path, renamedURL.path],
                flags: [renameFlag, renameFlag]
            )

            let fetchedProject = try ProjectStore(dbQueue: context.repository).fetchProject(id: context.project.id)
            let workspaceExport = try MeetingReadStore(database: context.repository).fetchSummaryExport(
                forMeetingId: context.meeting.id,
                type: .workspace
            )
            let project = try #require(fetchedProject)
            #expect(project.id == context.project.id)
            #expect(project.path == "Original")
            #expect(workspaceExport?.url == "vault:///Renamed/Summary.md")
            #expect(workspaceExport?.workspaceRelativePath == "Renamed/Summary.md")
        }

        @Test
        func multipleDirectoryRenamesNeverInventPrefixPairings() throws {
            let context = try makeContext(projectName: "First", summaryRelativePath: "First/Summary.md")
            defer { try? FileManager.default.removeItem(at: context.workspaceURL) }
            let secondProjectURL = context.workspaceURL.appending(path: "Second", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: secondProjectURL, withIntermediateDirectories: false)
            let secondProject = try ProjectStore(dbQueue: context.repository).createProject(
                workspaceId: context.project.workspaceId, parentProjectId: nil, name: "Second", description: "", projectType: nil
            )
            let second = try insertMeeting(
                project: secondProject,
                summaryRelativePath: "Second/Summary.md",
                repository: context.repository,
                database: context.database
            )
            let firstOld = context.workspaceURL.appending(path: "First", directoryHint: .isDirectory)
            let secondOld = secondProjectURL
            let firstNew = context.workspaceURL.appending(path: "First Renamed", directoryHint: .isDirectory)
            let secondNew = context.workspaceURL.appending(path: "Second Renamed", directoryHint: .isDirectory)
            try Data("First".utf8).write(to: firstOld.appending(path: "Summary.md"))
            try Data("Second".utf8).write(to: secondOld.appending(path: "Summary.md"))
            try FileManager.default.moveItem(at: firstOld, to: firstNew)
            try FileManager.default.moveItem(at: secondOld, to: secondNew)

            let renameFlag = UInt32(kFSEventStreamEventFlagItemRenamed)
                | UInt32(kFSEventStreamEventFlagItemIsDir)
            context.syncService.handleEvents(
                paths: [firstOld.path, secondOld.path, firstNew.path, secondNew.path],
                flags: Array(repeating: renameFlag, count: 4)
            )

            #expect(try MeetingReadStore(database: context.repository).fetchSummaryWorkspaceRelativePath(forMeetingId: context.meeting.id) == nil)
            #expect(try MeetingReadStore(database: context.repository).fetchSummaryWorkspaceRelativePath(forMeetingId: second.id) == nil)
            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: context.project.id)?.path == "First")
            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: secondProject.id)?.path == "Second")
        }

        @Test
        func directoryRemovalClearsSummaryPathWithoutChangingProject() throws {
            let context = try makeContext(projectName: "Project", summaryRelativePath: "Project/Summary.md")
            defer { try? FileManager.default.removeItem(at: context.workspaceURL) }
            let projectURL = context.workspaceURL.appending(path: "Project", directoryHint: .isDirectory)
            try Data("Summary".utf8).write(to: projectURL.appending(path: "Summary.md"), options: .atomic)
            try FileManager.default.removeItem(at: projectURL)

            context.syncService.handleEvents(
                paths: [projectURL.path],
                flags: [
                    UInt32(kFSEventStreamEventFlagItemRemoved)
                        | UInt32(kFSEventStreamEventFlagItemIsDir),
                ]
            )

            #expect(try MeetingReadStore(database: context.repository).fetchSummaryWorkspaceRelativePath(forMeetingId: context.meeting.id) == nil)
            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: context.project.id)?.name == "Project")
        }

        private func makeContext(
            projectName: String,
            summaryRelativePath: String,
            maximumEventRetryAttempts: Int = 5
        ) throws -> TestContext {
            let workspaceURL = FileManager.default.temporaryDirectory
                .appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(
                at: workspaceURL.appending(path: projectName, directoryHint: .isDirectory),
                withIntermediateDirectories: true
            )

            let manager = try AppDatabaseManager(path: ":memory:")
            let repository = manager.dbQueue
            let workspace = WorkspaceRecord(
                id: .v7(),
                path: workspaceURL.path,
                name: "Test Workspace",
                createdAt: .now,
                lastOpenedAt: .now
            )
            try WorkspaceStore(database: repository).insertWorkspace(workspace)
            let project = try ProjectStore(dbQueue: repository).createProject(
                workspaceId: workspace.id, parentProjectId: nil, name: projectName, description: "", projectType: nil
            )
            let meeting = MeetingRecord(
                id: .v7(),
                workspaceId: workspace.id,
                projectId: project.id,
                name: "Meeting",
                createdAt: .now,
                updatedAt: .now
            )
            try manager.dbQueue.write { db in
                try meeting.insert(db)
            }
            try MeetingWriteStore(database: repository).upsertSummary(
                SummaryContent(
                    meetingId: meeting.id,
                    title: "Summary",
                    document: SummaryDocument(title: "Summary", sections: []).databaseJSONString(),
                    createdAt: .now
                )
            )
            try MeetingWriteStore(database: repository).updateSummaryWorkspaceRelativePath(
                forMeetingId: meeting.id,
                relativePath: summaryRelativePath
            )

            return TestContext(
                workspaceURL: workspaceURL,
                database: manager,
                repository: repository,
                project: project,
                meeting: meeting,
                syncService: SummaryExportFileWatcher(
                    workspaceURL: workspaceURL,
                    dbQueue: manager.dataStore,
                    workspaceId: workspace.id,
                    maximumEventRetryAttempts: maximumEventRetryAttempts
                )
            )
        }

        private func insertMeeting(
            project: ProjectRecord,
            summaryRelativePath: String,
            repository: any WriteDatabase,
            database: AppDatabaseManager
        ) throws -> MeetingRecord {
            let meeting = MeetingRecord(
                id: .v7(),
                workspaceId: project.workspaceId,
                projectId: project.id,
                name: "Meeting",
                createdAt: .now,
                updatedAt: .now
            )
            try database.dbQueue.write { db in
                try meeting.insert(db)
            }
            try MeetingWriteStore(database: repository).upsertSummary(
                SummaryContent(
                    meetingId: meeting.id,
                    title: "Summary",
                    document: SummaryDocument(title: "Summary", sections: []).databaseJSONString(),
                    createdAt: .now
                )
            )
            try MeetingWriteStore(database: repository).updateSummaryWorkspaceRelativePath(
                forMeetingId: meeting.id,
                relativePath: summaryRelativePath
            )
            return meeting
        }

        private struct TestContext {
            let workspaceURL: URL
            let database: AppDatabaseManager
            let repository: any WriteDatabase
            let project: ProjectRecord
            let meeting: MeetingRecord
            let syncService: SummaryExportFileWatcher
        }
    }
#endif
