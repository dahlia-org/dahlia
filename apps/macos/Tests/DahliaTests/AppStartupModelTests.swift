import DahliaAI
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
import os
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct AppStartupModelTests {
        @Test
        func startRunsOnceAndIgnoresLateProgress() async {
            let model = AppStartupModel()
            var calls = 0
            await model.start {
                calls += 1
                model.show(.updating)
                #expect(model.state == .working(.updating))
                model.show(.loadingWorkspaces)
                model.show(.updating)
                #expect(model.state == .working(.loadingWorkspaces))
                return nil
            }
            await model.start {
                calls += 1
                return nil
            }
            model.show(.preparing)
            #expect(calls == 1)
            #expect(model.isReady)
        }

        @Test
        func databaseFailureCannotContinueOrRetry() async {
            let model = AppStartupModel()
            await model.start { throw CocoaError(.fileReadCorruptFile) }
            guard case .failed(_, canContinue: false) = model.state else {
                Issue.record("Expected a blocking failure")
                return
            }
            model.continueAfterWarning()
            await model.start {
                Issue.record("Must not retry")
                return nil
            }
            #expect(!model.isReady)
        }

        @Test
        func restoreWarningRequiresAcknowledgement() async throws {
            let model = AppStartupModel()
            let warning = try #require(AppStartupModel.restoreWarning(.failed("Unable to restore")))
            var readyCalls = 0
            await model.start(onReady: { readyCalls += 1 }) { warning }
            #expect(readyCalls == 0)
            #expect(model.state == .failed(details: warning, canContinue: true))
            #expect(!model.isReady)
            model.continueAfterWarning()
            model.continueAfterWarning()
            #expect(model.isReady)
            #expect(readyCalls == 1)
            #expect(AppStartupModel.restoreWarning(.none) == nil)
            #expect(AppStartupModel.restoreWarning(.completed([])) == nil)
        }

        @Test
        func quitWaitsForOwnedWorkAndConcurrentStartDoesNotDuplicateIt() async {
            let model = AppStartupModel()
            let (started, startedContinuation) = AsyncStream<Void>.makeStream()
            let (release, releaseContinuation) = AsyncStream<Void>.makeStream()
            var finished = false
            var readyCalls = 0
            let launch = Task {
                await model.start(onReady: { readyCalls += 1 }) {
                    startedContinuation.yield(())
                    startedContinuation.finish()
                    for await _ in release {
                        break
                    }
                    #expect(!Task.isCancelled)
                    finished = true
                    #expect(!model.beginWorkspaceLoading())
                    return nil
                }
            }
            for await _ in started {
                break
            }
            launch.cancel() // Closing the window cancels its caller, not the owned launch task.
            // The MainActor remains responsive while launch is suspended.
            #expect(!finished)
            #expect(!model.isReady)
            let duplicate = Task {
                await model.start {
                    Issue.record("Duplicate launch")
                    return nil
                }
            }
            let (quitting, quittingContinuation) = AsyncStream<Void>.makeStream()
            let termination = Task {
                quittingContinuation.yield(())
                quittingContinuation.finish()
                await model.prepareForTermination()
                #expect(finished)
            }
            for await _ in quitting {
                break
            }
            #expect(model.isTerminating)
            #expect(!finished)
            releaseContinuation.yield(())
            releaseContinuation.finish()
            await launch.value
            await duplicate.value
            await termination.value
            #expect(model.isTerminating)
            #expect(readyCalls == 0)
            model.cancelTermination()
            #expect(!model.isTerminating)
            #expect(readyCalls == 1)
        }

        @Test
        func quitCancelsWorkspaceLoadingAfterDurablePreparation() async {
            let model = AppStartupModel()
            let (started, continuation) = AsyncStream<Void>.makeStream()
            var cancelled = false
            var readyCalls = 0
            let launch = Task {
                await model.start(onReady: { readyCalls += 1 }) {
                    #expect(model.beginWorkspaceLoading())
                    continuation.yield(())
                    continuation.finish()
                    do {
                        // Stand in for a slow, cancellable network request, not a synchronization delay.
                        try await Task.sleep(for: .seconds(5))
                        Issue.record("Workspace loading was not cancelled")
                    } catch is CancellationError {
                        cancelled = true
                    }
                    return nil
                }
            }
            for await _ in started {
                break
            }
            await model.prepareForTermination()
            await launch.value
            #expect(cancelled)
            #expect(readyCalls == 0)
        }

        @Test
        func quitDoesNotWaitForUncancellableWorkspaceTokenRefresh() async {
            let model = AppStartupModel()
            let (started, continuation) = AsyncStream<Void>.makeStream()
            var release: CheckedContinuation<Void, Never>?
            var finished = false
            let launch = Task {
                await model.start {
                    #expect(model.beginWorkspaceLoading())
                    await withCheckedContinuation {
                        release = $0
                        continuation.yield(())
                        continuation.finish()
                    }
                    #expect(Task.isCancelled)
                    finished = true
                    return nil
                }
            }
            for await _ in started {
                break
            }
            await model.prepareForTermination()
            #expect(!finished)
            release?.resume()
            await launch.value
        }

        @Test
        func quitBeforeLaunchPreventsDatabaseWork() async {
            let model = AppStartupModel()
            await model.prepareForTermination()
            await model.start {
                Issue.record("Launch started during quit")
                return nil
            }
            #expect(!model.isReady)
        }

        @Test
        func recordingAndMeetingCreationWaitForStartupAcknowledgement() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Test", createdAt: .now, lastOpenedAt: .now)
            try await database.dbQueue.write { try workspace.insert($0) }
            let settings = AppSettings()
            settings.currentWorkspace = workspace
            let sidebar = SidebarViewModel(settings: settings)
            sidebar.setAppDatabase(database)
            defer { sidebar.setAppDatabase(nil) }
            let model = AppStartupModel()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .application,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: PiRuntimeService())),
                summaryGenerationRunner: SummaryService.runner(runtime: PiRuntimeService())
            )
            let coordinator = MeetingLaunchCoordinator(
                viewModel: viewModel,
                sidebarViewModel: sidebar,
                mainWindowNavigation: MainWindowNavigation(openMainWindow: {}, openMainWindowWithoutActivation: {}),
                onRecordingDidStart: {},
                onRecordingDidStop: {},
                isAppReady: { model.isReady && !model.isTerminating }
            )
            #expect(!coordinator.canStartNewMeeting)
            await model.start { "Restore warning" }
            coordinator.createEmptyMeeting()
            coordinator.createDraftMeeting()
            #expect(!viewModel.details.hasDraftMeeting)
            #expect(try await database.dbQueue.read(MeetingRecord.fetchCount) == 0)
            #expect(!coordinator.canStartNewMeeting)
            model.continueAfterWarning()
            #expect(coordinator.canStartNewMeeting)
            await model.prepareForTermination()
            #expect(!coordinator.canStartNewMeeting)
        }

        @Test
        func partialRestoreShowsBothSuccessfulAndFailedWorkspaces() throws {
            let request = WorkspaceBackupRestoreRequest(
                sourceWorkspaceId: .v7(), targetWorkspaceId: .v7(), mode: .newWorkspace, name: "Restored workspace"
            )
            let success = WorkspaceBackupRestoreResult(request: request, error: nil)
            let failure = WorkspaceBackupRestoreResult(request: request, error: "Disk full")
            #expect(AppStartupModel.restoreWarning(.completed([success])) == nil)
            let warning = try #require(AppStartupModel.restoreWarning(.completed([success, failure])))
            #expect(warning.contains(success.localizedMessage))
            #expect(warning.contains(failure.localizedMessage))
        }

        @Test
        func prepareDatabaseReportsRestoreFailureWithoutLosingExistingData() async throws {
            let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appending(path: "dahlia.sqlite")
            let initial = try AppDatabaseManager(path: url.path)
            let workspaceID = UUID.v7()
            try await initial.dbQueue.write { db in
                try db.execute(
                    sql: "INSERT INTO workspaces (id, path, name, createdAt, lastOpenedAt) VALUES (?, '/tmp/preserved', 'Preserved', ?, ?)",
                    arguments: [workspaceID, Date.now, Date.now]
                )
            }
            try initial.close()
            let marker = BackupService.pendingRestoreURL(applicationSupportURL: directory)
            try FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("invalid restore request".utf8).write(to: marker)
            var phases: [AppStartupModel.Phase] = []
            let (db, outcome) = try await PreparedAppDatabase.prepareDatabase(
                applicationSupportURL: directory, databaseURL: url
            ) { phases.append($0) }
            #expect(phases == [.restoring, .preparing])
            #expect(AppStartupModel.restoreWarning(outcome) != nil)
            #expect(try await db.dbQueue
                .read { try String.fetchOne($0, sql: "SELECT name FROM workspaces WHERE id = ?", arguments: [workspaceID]) } == "Preserved")
            try db.close()
        }

        @Test
        func prepareDatabaseCreatesAndReopensWithoutReportingUpdate() async throws {
            let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appending(path: "dahlia.sqlite")
            for _ in 0 ..< 2 {
                let (db, outcome) = try await PreparedAppDatabase.prepareDatabase(
                    applicationSupportURL: directory,
                    databaseURL: url
                ) { phase in
                    #expect(phase == .preparing)
                }
                #expect(outcome == .none)
                #expect(try await db.dbQueue.read { try AppDatabaseManager.migrator.hasCompletedMigrations($0) })
                try db.close()
            }
        }

        @Test(arguments: [false, true])
        func prepareDatabaseReplaysCleanupWithoutMovingSurvivingAudio(committed: Bool) async throws {
            let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let databaseURL = directory.appending(path: "dahlia.sqlite")
            let root = directory.appending(path: "BatchAudio")
            let original = root.appending(path: "recording.caf")
            let bytes = Data([1, 2, 3])
            try await Task.detached {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let database = try AppDatabaseManager.migratedFile(path: databaseURL.path)
                defer { try? database.close() }
                let workspace = WorkspaceRecord(id: .v7(), name: "Workspace", createdAt: .now, lastOpenedAt: .now)
                let meeting = MeetingRecord(id: .v7(), workspaceId: workspace.id, name: "Meeting", createdAt: .now, updatedAt: .now)
                try database.dbQueue.write { db in
                    try workspace.insert(db)
                    try meeting.insert(db)
                }
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                try bytes.write(to: original)
                let files = try BatchAudioCleanupService.planFiles([.init(baseURL: root, relativePath: original.lastPathComponent)])
                let journal = try RecordingAudioDeletionJournal(
                    meetingIds: [meeting.id], sessions: [], files: files, managedRootURL: root
                )
                defer { withExtendedLifetime(journal) {} }
                if committed {
                    try database.dbQueue.write { try MeetingRecord.deleteOne($0, key: meeting.id) }
                }
            }.value
            let (database, _) = try await PreparedAppDatabase.prepareDatabase(applicationSupportURL: directory, databaseURL: databaseURL) { _ in }
            defer { try? database.close() }
            #expect(FileManager.default.fileExists(atPath: original.path) == !committed)
            if !committed { #expect(try Data(contentsOf: original) == bytes) }
        }

        @Test(arguments: [false, true])
        func unavailableLegacyAudioDoesNotBlockOtherWorkspacesAtStartup(committed: Bool) async throws {
            let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let databaseURL = directory.appending(path: "dahlia.sqlite")
            let root = directory.appending(path: "BatchAudio")
            let volume = directory.appending(path: "legacy-volume")
            let offline = directory.appending(path: "offline-volume")
            let bytes = Data([7, 8, 9])
            let otherWorkspaceId = try await Task.detached {
                try FileManager.default.createDirectory(at: volume, withIntermediateDirectories: true)
                let database = try AppDatabaseManager.migratedFile(path: databaseURL.path)
                defer { try? database.close() }
                let workspace = WorkspaceRecord(id: .v7(), path: volume.path, name: "External", createdAt: .now, lastOpenedAt: .now)
                let other = WorkspaceRecord(id: .v7(), name: "Local", createdAt: .now, lastOpenedAt: .now)
                let meeting = MeetingRecord(id: .v7(), workspaceId: workspace.id, name: "Meeting", createdAt: .now, updatedAt: .now)
                try database.dbQueue.write { db in
                    try workspace.insert(db)
                    try other.insert(db)
                    try meeting.insert(db)
                }
                let original = volume.appending(path: "legacy.caf")
                try bytes.write(to: original)
                let files = try BatchAudioCleanupService.planFiles([.init(baseURL: volume, relativePath: "legacy.caf")])
                let journal = try RecordingAudioDeletionJournal(meetingIds: [meeting.id], sessions: [], files: files, managedRootURL: root)
                defer { withExtendedLifetime(journal) {} }
                try FileManager.default.moveItem(at: volume, to: offline)
                if committed { try database.dbQueue.write { try MeetingRecord.deleteOne($0, key: meeting.id) } }
                return other.id
            }.value
            // A disposable directory rename simulates offline contents; force the volume check to fail too.
            let journalRoot = root.appending(path: ".parent-deletions")
            let intent = try #require(FileManager.default.contentsOfDirectory(at: journalRoot, includingPropertiesForKeys: nil).first)
            let planURL = intent.appending(path: "plan.json")
            var plan = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: planURL)) as? [String: Any])
            var volumes = try #require(plan["volumes"] as? [[String: Any]])
            for index in volumes.indices {
                volumes[index]["uuid"] = UUID().uuidString
            }
            plan["volumes"] = volumes
            try JSONSerialization.data(withJSONObject: plan).write(to: planURL)
            let (database, _) = try await PreparedAppDatabase.prepareDatabase(applicationSupportURL: directory, databaseURL: databaseURL) { _ in }
            defer { try? database.close() }
            #expect(try await database.dbQueue.read { try WorkspaceRecord.fetchOne($0, key: otherWorkspaceId) } != nil)
            #expect(try FileManager.default.contentsOfDirectory(atPath: journalRoot.path).count == (committed ? 1 : 0))
            try FileManager.default.moveItem(at: offline, to: volume)
            #expect(try Data(contentsOf: volume.appending(path: "legacy.caf")) == bytes)
        }

        @Test
        func migrationNotificationOnlyRunsForPendingMigrations() throws {
            let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appending(path: "dahlia.sqlite")
            let queue = try DatabaseQueue(path: url.path)
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v41_vaultAISettingsBackfill")
            try queue.close()
            let notifications = OSAllocatedUnfairLock(initialState: 0)
            let onMigration: @Sendable () -> Void = { notifications.withLock { $0 += 1 } }
            let upgraded = try AppDatabaseManager(path: url.path, onMigration: onMigration)
            #expect(notifications.withLock { $0 } == 1)
            try upgraded.close()
            let reopened = try AppDatabaseManager(path: url.path, onMigration: onMigration)
            #expect(notifications.withLock { $0 } == 1)
            try reopened.close()
        }
    }
#endif
