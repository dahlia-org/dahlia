@preconcurrency import AVFoundation
import DahliaRecordingWorkflow
import DahliaStorage
import Foundation
import GRDB
import Synchronization
@testable import DahliaDomain
@testable import DahliaFoundation
#if canImport(Testing)
    import Testing
    @testable import Dahlia
    @testable import DahliaUI

    @MainActor
    struct ProjectWorkspaceServiceTests {
        @Test
        func childAppearanceEditsAreIgnoredAndRootAppearanceSurvivesReparenting() async throws {
            let context = try makeContext(usesExportFolder: false)
            defer { try? FileManager.default.removeItem(at: context.rootURL) }
            let style = ProjectAppearance(icon: .book, color: .green)
            let parent = try await context.service.createProject(name: "Parent", parentProjectId: nil, appearance: style)
            let child = try await context.service.createProject(name: "Child", parentProjectId: parent.id, appearance: style)
            #expect(child.appearance == nil)
            let updated = try context.service.updateProject(
                id: child.id, name: child.name, parentProjectId: parent.id,
                projectType: .undefined, description: "Updated", expectedRevision: child.revision, appearance: style
            )
            #expect(updated.appearance == nil)
            let promoted = try context.service.updateProject(
                id: child.id, name: child.name, parentProjectId: nil,
                projectType: .undefined, description: "Updated", expectedRevision: updated.revision, appearance: style
            )
            #expect(promoted.appearance == style)
            let demoted = try await context.service.reparentProject(id: child.id, parentProjectId: parent.id, expectedRevision: promoted.revision)
            #expect(demoted.appearance == style)
            let renamed = try await context.service.renameProject(id: child.id, newName: "Renamed", expectedRevision: demoted.revision)
            #expect(renamed.appearance == style)
            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: parent.id)?.appearance == style)
        }

        @Test
        func createsProjectsWithoutALocalExportFolder() async throws {
            let context = try makeContext(usesExportFolder: false)
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let parent = try await context.service.createProject(name: "Parent", parentProjectId: nil)
            let child = try await context.service.createProject(name: "Child", parentProjectId: parent.id)

            #expect(parent.path == "Parent")
            #expect(child.path == "Parent/Child")
        }

        @Test
        func createsRootAndOneSubprojectWithoutCreatingDirectories() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let parent = try await context.service.createProject(name: "Parent", parentProjectId: nil)
            let child = try await context.service.createProject(name: "Child", parentProjectId: parent.id)

            #expect(parent.path == "Parent")
            #expect(child.path == "Parent/Child")
            await #expect(throws: ProjectWorkspaceError.hierarchyTooDeep) {
                try await context.service.createProject(name: "Grandchild", parentProjectId: child.id)
            }
            #expect(!FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: parent.path).path))
            #expect(!FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: child.path).path))
        }

        @Test
        func appearanceChangePersistsAndIncrementsProjectRevision() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }
            let project = try await context.service.createProject(name: "Project", parentProjectId: nil)
            let updated = try context.service.updateProject(
                id: project.id, name: project.name, parentProjectId: nil,
                projectType: .undefined, description: project.description,
                expectedRevision: project.revision,
                appearance: ProjectAppearance(icon: .music, color: .purple)
            )
            #expect(updated.revision == project.revision + 1)
            let stored = try #require(try ProjectStore(dbQueue: context.repository).fetchProject(id: project.id))
            #expect(stored.icon == ProjectIcon.music.rawValue)
            #expect(stored.color == "purple")
            #expect(throws: ProjectWorkspaceError.self) {
                try context.service.updateProject(
                    id: project.id, name: project.name, parentProjectId: nil,
                    projectType: .undefined, description: project.description,
                    expectedRevision: project.revision,
                    appearance: ProjectAppearance(icon: .folder, color: .blue)
                )
            }
        }

        @Test(arguments: ["", ".hidden", "_internal", "a/b", "a:b", "..", "../Outside"])
        func rejectsInvalidNames(name: String) async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            await #expect(throws: ProjectWorkspaceError.self) {
                try await context.service.createProject(name: name, parentProjectId: nil)
            }
            #expect(try ProjectStore(dbQueue: context.repository).fetchAllProjects(workspaceId: context.workspace.id).isEmpty)
            #expect(!FileManager.default.fileExists(atPath: context.rootURL.appending(path: "Outside").path))
        }

        @Test
        func allowsDuplicateSiblingNamesIgnoringCase() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let first = try await context.service.createProject(name: "Project", parentProjectId: nil)
            let second = try await context.service.createProject(name: "project", parentProjectId: nil)

            #expect(first.id != second.id)
            #expect(try ProjectStore(dbQueue: context.repository).fetchAllProjects(workspaceId: context.workspace.id).count == 2)
        }

        @Test
        func fetchOrCreateReturnsExistingNormalizedRootIdentity() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let original = try await context.service.createProject(name: "Project", parentProjectId: nil)
            let fetched = try await context.service.fetchOrCreateRootProject(name: "project")

            #expect(fetched.id == original.id)
            #expect(fetched.name == "Project")
            #expect(try ProjectStore(dbQueue: context.repository).fetchAllProjects(workspaceId: context.workspace.id).count == 1)
        }

        @Test
        func allowsUnicodeEquivalentSiblingNames() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let first = try await context.service.createProject(name: "Équipe", parentProjectId: nil)
            let second = try await context.service.createProject(name: "e\u{301}QUIPE", parentProjectId: nil)

            #expect(first.id != second.id)
            #expect(try ProjectStore(dbQueue: context.repository).fetchAllProjects(workspaceId: context.workspace.id).count == 2)
        }

        @Test
        func deletingDuplicatePathUsesProjectIdentity() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let roots = try await [
                context.service.createProject(name: "Project", parentProjectId: nil),
                context.service.createProject(name: "Project", parentProjectId: nil),
            ].sorted { $0.id.uuidString < $1.id.uuidString }
            let retainedRoot = roots[0]
            let deletedRoot = roots[1]
            let retainedChild = try await context.service.createProject(name: "Child", parentProjectId: retainedRoot.id)
            let deletedChild = try await context.service.createProject(name: "Child", parentProjectId: deletedRoot.id)
            let retainedMeeting = try insertMeeting(projectId: retainedChild.id, context: context)
            let deletedMeeting = try insertMeeting(projectId: deletedChild.id, context: context)

            try await context.service.deleteProjectHierarchy(
                id: deletedRoot.id,
                meetingDisposition: .deleteMeetings
            )

            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: retainedRoot.id) != nil)
            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: retainedChild.id) != nil)
            #expect(try MeetingReadStore(database: context.repository).fetchMeeting(id: retainedMeeting.id) != nil)
            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: deletedRoot.id) == nil)
            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: deletedChild.id) == nil)
            #expect(try MeetingReadStore(database: context.repository).fetchMeeting(id: deletedMeeting.id) == nil)
        }

        @Test
        func existingDirectoryDoesNotBlockProjectCreationButOverlongNameDoes() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            try FileManager.default.createDirectory(
                at: context.workspaceURL.appending(path: "Existing"),
                withIntermediateDirectories: false
            )

            let project = try await context.service.createProject(name: "existing", parentProjectId: nil)
            await #expect(throws: ProjectWorkspaceError.self) {
                try await context.service.createProject(name: String(repeating: "é", count: 128), parentProjectId: nil)
            }
            #expect(project.path == "existing")
            #expect(try ProjectStore(dbQueue: context.repository).fetchAllProjects(workspaceId: context.workspace.id).count == 1)
        }

        @Test
        func createsChildWithoutParentDirectory() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let parent = try await context.service.createProject(name: "Parent", parentProjectId: nil)
            let child = try await context.service.createProject(name: "Child", parentProjectId: parent.id)

            #expect(child.path == "Parent/Child")
            #expect(!FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: parent.path).path))
        }

        @Test
        func projectCreationNeverWritesThroughAnExistingSymlink() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let outsideURL = context.rootURL.appending(path: "Outside", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: outsideURL, withIntermediateDirectories: false)
            let parentURL = context.workspaceURL.appending(path: "Parent", directoryHint: .isDirectory)
            try FileManager.default.createSymbolicLink(at: parentURL, withDestinationURL: outsideURL)

            let parent = try await context.service.createProject(name: "Parent", parentProjectId: nil)
            let child = try await context.service.createProject(name: "Child", parentProjectId: parent.id)

            #expect(!FileManager.default.fileExists(atPath: outsideURL.appending(path: "Child").path))
            #expect(child.path == "Parent/Child")
        }

        @Test
        func renamingProjectWithoutTrackedSummaryDoesNotTouchSymlinkedDirectory() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let outsideURL = context.rootURL.appending(path: "Outside", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: outsideURL, withIntermediateDirectories: false)
            let projectURL = context.workspaceURL.appending(path: "Source", directoryHint: .isDirectory)
            try FileManager.default.createSymbolicLink(at: projectURL, withDestinationURL: outsideURL)

            let project = try await context.service.createProject(name: "Source", parentProjectId: nil)
            let renamed = try await context.service.renameProject(id: project.id, newName: "Renamed")

            #expect(FileManager.default.fileExists(atPath: outsideURL.path))
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: projectURL.path) == outsideURL.path)
            #expect(renamed.id == project.id)
            #expect(renamed.path == "Renamed")
        }

        @Test
        func deletingNameWithSQLWildcardDoesNotDeleteSiblingPrefix() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let source = try await context.service.createProject(name: "100%", parentProjectId: nil)
            let sibling = try await context.service.createProject(name: "1000", parentProjectId: nil)

            try await context.service.deleteProjectHierarchy(id: source.id, meetingDisposition: .deleteMeetings)

            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: source.id) == nil)
            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: sibling.id)?.name == "1000")
            #expect(!FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "1000").path))
        }

        @Test
        func renamesHierarchyAndStoredSummaryPaths() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let parent = try await context.service.createProject(name: "Original", parentProjectId: nil)
            let child = try await context.service.createProject(name: "Child", parentProjectId: parent.id)
            try ProjectStore(dbQueue: context.repository).updateProjectDescription(
                id: child.id,
                workspaceId: context.workspace.id,
                description: "Keep me"
            )
            let meeting = try insertMeeting(projectId: child.id, context: context)
            try insertSummary(
                meetingId: meeting.id,
                path: "Original/Child/Summary.md",
                context: context,
                writeFile: true
            )
            try Data("Unrelated".utf8).write(
                to: context.workspaceURL.appending(path: "Original/keep.txt"),
                options: .atomic
            )

            let renamed = try await context.service.renameProject(id: parent.id, newName: "Renamed")

            let fetchedChildRecord = try ProjectStore(dbQueue: context.repository).fetchProject(id: child.id)
            let workspaceExport = try MeetingReadStore(database: context.repository).fetchSummaryExport(
                forMeetingId: meeting.id,
                type: .workspace
            )
            let fetchedChild = try #require(fetchedChildRecord)
            #expect(renamed.path == "Renamed")
            #expect(fetchedChild.path == "Renamed/Child")
            #expect(fetchedChild.description == "Keep me")
            #expect(workspaceExport?.url == "vault:///Renamed/Child/Summary.md")
            #expect(workspaceExport?.workspaceRelativePath == "Renamed/Child/Summary.md")
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Renamed/Child/Summary.md").path))
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Original/keep.txt").path))
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Original/Child").path))
        }

        @Test
        func renameLeavesLegacySummaryOutsideDerivedProjectPathUntouched() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let project = try await context.service.createProject(name: "Original", parentProjectId: nil)
            let meeting = try insertMeeting(projectId: project.id, context: context)
            try FileManager.default.createDirectory(
                at: context.workspaceURL.appending(path: "Legacy", directoryHint: .isDirectory),
                withIntermediateDirectories: false
            )
            try insertSummary(
                meetingId: meeting.id,
                path: "Legacy/Summary.md",
                context: context,
                writeFile: true
            )

            _ = try await context.service.renameProject(id: project.id, newName: "Renamed")

            #expect(try MeetingReadStore(database: context.repository)
                .fetchSummaryWorkspaceRelativePath(forMeetingId: meeting.id) == "Legacy/Summary.md")
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Legacy/Summary.md").path))
        }

        @Test
        func renameRejectsSummarySharedWithRetainedLegacyExport() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let root = try await context.service.createProject(name: "Acme", parentProjectId: nil)
            let child = try await context.service.createProject(name: "Child", parentProjectId: root.id)
            let rootMeeting = try insertMeeting(projectId: root.id, context: context)
            let childMeeting = try insertMeeting(projectId: child.id, context: context)
            try insertSummary(
                meetingId: rootMeeting.id,
                path: "Acme/Shared.md",
                context: context,
                writeFile: true
            )
            try insertSummary(
                meetingId: childMeeting.id,
                path: "Acme/Shared.md",
                context: context
            )

            await #expect(throws: ProjectWorkspaceError.summaryFileShared("Shared.md")) {
                try await context.service.renameProject(id: root.id, newName: "Renamed")
            }

            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: root.id)?.name == "Acme")
            #expect(try MeetingReadStore(database: context.repository).fetchSummaryWorkspaceRelativePath(forMeetingId: rootMeeting.id)
                == "Acme/Shared.md")
            #expect(try MeetingReadStore(database: context.repository).fetchSummaryWorkspaceRelativePath(forMeetingId: childMeeting.id)
                == "Acme/Shared.md")
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Acme/Shared.md").path))
            #expect(!FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Renamed/Shared.md").path))
        }

        @Test
        func descriptionUpdateRejectsStaleRevision() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let project = try await context.service.createProject(name: "Project", parentProjectId: nil)
            _ = try ProjectStore(dbQueue: context.repository).updateProjectDescription(
                id: project.id,
                workspaceId: context.workspace.id,
                description: "External update"
            )

            await #expect(throws: ProjectWorkspaceError.staleRevision(current: project.revision + 1)) {
                try await context.service.updateProjectDescription(
                    id: project.id,
                    description: "Stale draft",
                    expectedRevision: project.revision
                )
            }
            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: project.id)?.description == "External update")
        }

        @Test
        func locationAndTypeUpdatesRejectStaleRevision() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let root = try await context.service.createProject(
                name: "Root",
                parentProjectId: nil,
                projectType: .customer
            )
            let destination = try await context.service.createProject(name: "Destination", parentProjectId: nil)
            _ = try ProjectStore(dbQueue: context.repository).updateProjectDescription(
                id: root.id,
                workspaceId: context.workspace.id,
                description: "External update"
            )

            await #expect(throws: ProjectWorkspaceError.staleRevision(current: root.revision + 1)) {
                try await context.service.renameProject(
                    id: root.id,
                    newName: "Renamed",
                    expectedRevision: root.revision
                )
            }
            await #expect(throws: ProjectWorkspaceError.staleRevision(current: root.revision + 1)) {
                try await context.service.reparentProject(
                    id: root.id,
                    parentProjectId: destination.id,
                    expectedRevision: root.revision
                )
            }
            await #expect(throws: ProjectWorkspaceError.staleRevision(current: root.revision + 1)) {
                try await context.service.updateRootProjectType(
                    id: root.id,
                    projectType: .internal,
                    expectedRevision: root.revision
                )
            }

            let unchanged = try ProjectStore(dbQueue: context.repository).fetchProject(id: root.id)
            #expect(unchanged?.name == "Root")
            #expect(unchanged?.parentProjectId == nil)
            #expect(unchanged?.projectType == .customer)
        }

        @Test
        func reparentsChildPreservesUUIDAndUpdatesInheritedTypeAndSummaryPath() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let customer = try await context.service.createProject(
                name: "Customer",
                parentProjectId: nil,
                projectType: .customer
            )
            let work = try await context.service.createProject(name: "Work", parentProjectId: customer.id)
            let internalRoot = try await context.service.createProject(
                name: "Internal",
                parentProjectId: nil,
                projectType: .internal
            )
            let meeting = try insertMeeting(projectId: work.id, context: context)
            try insertSummary(
                meetingId: meeting.id,
                path: "Customer/Work/Summary.md",
                context: context,
                writeFile: true
            )

            let moved = try await context.service.reparentProject(id: work.id, parentProjectId: internalRoot.id)
            let projects = try ProjectStore(dbQueue: context.repository).fetchAllProjects(workspaceId: context.workspace.id)
            let effectiveType = ProjectRecord.effectiveType(for: work.id, records: projects)

            #expect(moved.id == work.id)
            #expect(moved.path == "Internal/Work")
            #expect(effectiveType?.type == .internal)
            #expect(effectiveType?.ownerProjectId == internalRoot.id)
            #expect(try MeetingReadStore(database: context.repository).fetchSummaryWorkspaceRelativePath(forMeetingId: meeting.id)
                == "Internal/Work/Summary.md")
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Internal/Work/Summary.md").path))
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Customer/Work").path))
        }

        @Test
        func rejectsMovingRootWithChildUnderAnotherRoot() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let source = try await context.service.createProject(name: "Source", parentProjectId: nil)
            _ = try await context.service.createProject(name: "Child", parentProjectId: source.id)
            let destination = try await context.service.createProject(name: "Destination", parentProjectId: nil)

            await #expect(throws: ProjectWorkspaceError.hierarchyTooDeep) {
                try await context.service.reparentProject(id: source.id, parentProjectId: destination.id)
            }
            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: source.id)?.parentProjectId == nil)
        }

        @Test
        func movingChildToWorkspaceRootPreservesItsPreviousEffectiveType() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let root = try await context.service.createProject(
                name: "Customer",
                parentProjectId: nil,
                projectType: .customer
            )
            let child = try await context.service.createProject(name: "Work", parentProjectId: root.id)

            let moved = try await context.service.reparentProject(id: child.id, parentProjectId: nil)
            let projects = try ProjectStore(dbQueue: context.repository).fetchAllProjects(workspaceId: context.workspace.id)

            #expect(moved.id == child.id)
            #expect(moved.parentProjectId == nil)
            #expect(moved.projectType == .customer)
            #expect(ProjectRecord.effectiveType(for: child.id, records: projects)?.type == .customer)
        }

        @Test
        func movingChildlessRootUnderRootDropsExplicitType() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let customer = try await context.service.createProject(
                name: "Customer",
                parentProjectId: nil,
                projectType: .customer
            )
            let internalRoot = try await context.service.createProject(
                name: "Internal",
                parentProjectId: nil,
                projectType: .internal
            )

            let moved = try await context.service.reparentProject(id: customer.id, parentProjectId: internalRoot.id)
            let projects = try ProjectStore(dbQueue: context.repository).fetchAllProjects(workspaceId: context.workspace.id)

            #expect(moved.parentProjectId == internalRoot.id)
            #expect(moved.projectType == nil)
            #expect(ProjectRecord.effectiveType(for: customer.id, records: projects)?.type == .internal)
        }

        @Test
        func rootTypeChangePropagatesAndChildTypeUpdateIsRejected() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let root = try await context.service.createProject(name: "Root", parentProjectId: nil)
            let child = try await context.service.createProject(name: "Child", parentProjectId: root.id)

            _ = try await context.service.updateRootProjectType(id: root.id, projectType: .personal)
            let projects = try ProjectStore(dbQueue: context.repository).fetchAllProjects(workspaceId: context.workspace.id)

            #expect(ProjectRecord.effectiveType(for: child.id, records: projects)?.type == .personal)
            await #expect(throws: ProjectWorkspaceError.typeOwnedByRoot) {
                try await context.service.updateRootProjectType(id: child.id, projectType: .internal)
            }
        }

        @Test
        func rejectsSelfDescendantAndOtherWorkspaceParents() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let root = try await context.service.createProject(name: "Root", parentProjectId: nil)
            let child = try await context.service.createProject(name: "Child", parentProjectId: root.id)
            await #expect(throws: ProjectWorkspaceError.cycleDetected) {
                try await context.service.reparentProject(id: root.id, parentProjectId: child.id)
            }

            let otherWorkspaceID = UUID.v7()
            let otherProjectID = UUID.v7()
            try await context.database.dbQueue.write { db in
                try WorkspaceRecord(
                    id: otherWorkspaceID,
                    path: context.rootURL.appending(path: "Other").path,
                    name: "Other",
                    createdAt: .now,
                    lastOpenedAt: .now
                ).insert(db)
                try ProjectRecord(
                    id: otherProjectID,
                    workspaceId: otherWorkspaceID,
                    parentProjectId: nil,
                    name: "Other",
                    createdAt: .now,
                    projectType: .undefined
                ).insert(db)
            }
            await #expect(throws: ProjectWorkspaceError.projectNotFound) {
                try await context.service.reparentProject(id: child.id, parentProjectId: otherProjectID)
            }
            await #expect(throws: ProjectWorkspaceError.projectNotFound) {
                try await context.service.updateRootProjectType(id: otherProjectID, projectType: .customer)
            }
            await #expect(throws: ProjectWorkspaceError.projectNotFound) {
                try await context.service.updateProjectDescription(id: otherProjectID, description: "Cross Workspace")
            }
        }

        @Test
        func safelyRenamesWhenOnlyLetterCaseChanges() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let project = try await context.service.createProject(name: "Project", parentProjectId: nil)
            let renamed = try await context.service.renameProject(id: project.id, newName: "project")

            #expect(renamed.id == project.id)
            #expect(renamed.name == "project")
            #expect(!FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "project").path))
        }

        @Test
        func updatesProjectFromAWorkerExecutor() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let project = try await context.service.createProject(name: "Original", parentProjectId: nil)
            let service = context.service
            let updated = try await Task.detached(priority: .userInitiated) {
                try service.updateProject(
                    id: project.id,
                    name: "Updated",
                    parentProjectId: nil,
                    projectType: .customer,
                    description: "Edited away from MainActor",
                    expectedRevision: project.revision
                )
            }.value

            #expect(updated.name == "Updated")
            #expect(updated.description == "Edited away from MainActor")
            #expect(updated.projectType == .customer)
        }

        @Test
        func restoresSummaryAndRemovesNewOutputDirectoryWhenRenameDatabaseUpdateFails() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let project = try await context.service.createProject(name: "Original", parentProjectId: nil)
            let meeting = try insertMeeting(projectId: project.id, context: context)
            try insertSummary(
                meetingId: meeting.id,
                path: "Original/Summary.md",
                context: context,
                writeFile: true
            )
            try await context.database.dbQueue.write { db in
                try db.execute(sql: """
                CREATE TRIGGER fail_project_rename
                BEFORE UPDATE OF name ON projects
                BEGIN
                    SELECT RAISE(ABORT, 'forced rename failure');
                END
                """)
            }

            await #expect(throws: (any Error).self) {
                try await context.service.renameProject(id: project.id, newName: "Renamed")
            }
            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: project.id)?.name == "Original")
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Original/Summary.md").path))
            #expect(!FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Renamed").path))
        }
    }

    extension ProjectWorkspaceServiceTests {
        @Test
        func movesStoredSummaryWithMeeting() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let source = try await context.service.createProject(name: "Source", parentProjectId: nil)
            let destination = try await context.service.createProject(name: "Destination", parentProjectId: nil)
            let meeting = try insertMeeting(projectId: source.id, context: context)
            try insertSummary(
                meetingId: meeting.id,
                path: "Source/Summary.md",
                context: context,
                writeFile: true
            )
            try await context.database.dbQueue.write { db in
                try SummaryExportRecord.setURL(
                    SummaryExportRecord.googleDocsURL(fileId: "google-document-id"),
                    meetingId: meeting.id,
                    type: .googleDocs,
                    in: db
                )
            }

            try await context.service.moveMeeting(id: meeting.id, toProjectId: destination.id)
            let movedMeeting = try await context.database.dbQueue.read { db in
                try MeetingRecord.fetchOne(db, key: meeting.id)
            }
            let workspaceExport = try MeetingReadStore(database: context.repository).fetchSummaryExport(
                forMeetingId: meeting.id,
                type: .workspace
            )
            #expect(movedMeeting?.projectId == destination.id)
            #expect(workspaceExport?.workspaceRelativePath == "Destination/Summary.md")
            #expect(
                try MeetingReadStore(database: context.repository).fetchSummaryExport(forMeetingId: meeting.id, type: .googleDocs)?.googleDocumentID
                    == "google-document-id"
            )
            #expect(!FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Source/Summary.md").path))
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Destination/Summary.md").path))
        }

        @Test
        func movesStoredSummaryToWorkspaceRootWhenProjectIsCleared() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let source = try await context.service.createProject(name: "Source", parentProjectId: nil)
            let meeting = try insertMeeting(projectId: source.id, context: context)
            try insertSummary(
                meetingId: meeting.id,
                path: "Source/Summary.md",
                context: context,
                writeFile: true
            )

            try await context.service.moveMeeting(id: meeting.id, toProjectId: nil)

            let movedMeeting = try await context.database.dbQueue.read { db in
                try MeetingRecord.fetchOne(db, key: meeting.id)
            }
            #expect(movedMeeting?.projectId == nil)
            #expect(try MeetingReadStore(database: context.repository).fetchSummaryWorkspaceRelativePath(forMeetingId: meeting.id) == "Summary.md")
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Summary.md").path))
        }

        @Test
        func clearsMissingSummaryExportAndStillMovesMeeting() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let source = try await context.service.createProject(name: "Source", parentProjectId: nil)
            let destination = try await context.service.createProject(name: "Destination", parentProjectId: nil)
            let meeting = try insertMeeting(projectId: source.id, context: context)
            try insertSummary(meetingId: meeting.id, path: "Source/Missing.md", context: context)
            let outsideURL = context.rootURL.appending(path: "Outside", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: outsideURL, withIntermediateDirectories: false)
            try FileManager.default.createSymbolicLink(
                at: context.workspaceURL.appending(path: "Destination", directoryHint: .isDirectory),
                withDestinationURL: outsideURL
            )

            try await context.service.moveMeeting(id: meeting.id, toProjectId: destination.id)

            let movedMeeting = try await context.database.dbQueue.read { db in
                try MeetingRecord.fetchOne(db, key: meeting.id)
            }
            #expect(movedMeeting?.projectId == destination.id)
            #expect(try MeetingReadStore(database: context.repository).fetchSummaryWorkspaceRelativePath(forMeetingId: meeting.id) == nil)
            #expect(!FileManager.default.fileExists(atPath: outsideURL.appending(path: "Missing.md").path))
        }

        @Test
        func doesNotMoveSummaryThroughProjectSymlinkOutsideWorkspace() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let source = try await context.service.createProject(name: "Source", parentProjectId: nil)
            let destination = try await context.service.createProject(name: "Destination", parentProjectId: nil)
            let meeting = try insertMeeting(projectId: source.id, context: context)
            let sourceURL = context.workspaceURL.appending(path: "Source", directoryHint: .isDirectory)
            let outsideURL = context.rootURL.appending(path: "Outside", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: outsideURL, withIntermediateDirectories: false)
            try Data("Outside".utf8).write(to: outsideURL.appending(path: "Summary.md"), options: .atomic)
            try FileManager.default.createSymbolicLink(at: sourceURL, withDestinationURL: outsideURL)
            try insertSummary(meetingId: meeting.id, path: "Source/Summary.md", context: context)

            await #expect(throws: ProjectWorkspaceError.invalidMoveDestination) {
                try await context.service.moveMeeting(id: meeting.id, toProjectId: destination.id)
            }

            let unchangedMeeting = try await context.database.dbQueue.read { db in
                try MeetingRecord.fetchOne(db, key: meeting.id)
            }
            #expect(unchangedMeeting?.projectId == source.id)
            #expect(try MeetingReadStore(database: context.repository)
                .fetchSummaryWorkspaceRelativePath(forMeetingId: meeting.id) == "Source/Summary.md")
            #expect(FileManager.default.fileExists(atPath: outsideURL.appending(path: "Summary.md").path))
            #expect(!FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Destination/Summary.md").path))
        }

        @Test
        func rejectsDestinationProjectSymlinkOutsideWorkspace() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let source = try await context.service.createProject(name: "Source", parentProjectId: nil)
            let destination = try await context.service.createProject(name: "Destination", parentProjectId: nil)
            let meeting = try insertMeeting(projectId: source.id, context: context)
            try insertSummary(
                meetingId: meeting.id,
                path: "Source/Summary.md",
                context: context,
                writeFile: true
            )
            let destinationURL = context.workspaceURL.appending(path: "Destination", directoryHint: .isDirectory)
            let outsideURL = context.rootURL.appending(path: "Outside", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: outsideURL, withIntermediateDirectories: false)
            try FileManager.default.createSymbolicLink(at: destinationURL, withDestinationURL: outsideURL)

            await #expect(throws: ProjectWorkspaceError.invalidMoveDestination) {
                try await context.service.moveMeeting(id: meeting.id, toProjectId: destination.id)
            }

            #expect(try MeetingReadStore(database: context.repository)
                .fetchSummaryWorkspaceRelativePath(forMeetingId: meeting.id) == "Source/Summary.md")
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Source/Summary.md").path))
            #expect(!FileManager.default.fileExists(atPath: outsideURL.appending(path: "Summary.md").path))
        }

        @Test
        func preservesSummaryAndExportWhenFileInspectionFails() async throws {
            struct InspectionFailure: Error {}

            let context = try makeContext(summaryFileResolver: { _, _ in throw InspectionFailure() })
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let source = try await context.service.createProject(name: "Source", parentProjectId: nil)
            let destination = try await context.service.createProject(name: "Destination", parentProjectId: nil)
            let meeting = try insertMeeting(projectId: source.id, context: context)
            try insertSummary(
                meetingId: meeting.id,
                path: "Source/Summary.md",
                context: context,
                writeFile: true
            )

            await #expect(throws: InspectionFailure.self) {
                try await context.service.moveMeeting(id: meeting.id, toProjectId: destination.id)
            }

            #expect(try MeetingReadStore(database: context.repository)
                .fetchSummaryWorkspaceRelativePath(forMeetingId: meeting.id) == "Source/Summary.md")
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Source/Summary.md").path))
            #expect(!FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Destination/Summary.md").path))
        }

        @Test
        func rejectsMovingOneMeetingWhenSummaryFileIsShared() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let source = try await context.service.createProject(name: "Source", parentProjectId: nil)
            let destination = try await context.service.createProject(name: "Destination", parentProjectId: nil)
            let movingMeeting = try insertMeeting(projectId: source.id, context: context)
            let remainingMeeting = try insertMeeting(projectId: source.id, context: context)
            try insertSummary(
                meetingId: movingMeeting.id,
                path: "Source/Summary.md",
                context: context,
                writeFile: true
            )
            try insertSummary(meetingId: remainingMeeting.id, path: "source/summary.md", context: context)

            await #expect(throws: ProjectWorkspaceError.summaryFileShared("Summary.md")) {
                try await context.service.moveMeeting(id: movingMeeting.id, toProjectId: destination.id)
            }

            #expect(try MeetingReadStore(database: context.repository)
                .fetchSummaryWorkspaceRelativePath(forMeetingId: movingMeeting.id) == "Source/Summary.md")
            #expect(try MeetingReadStore(database: context.repository)
                .fetchSummaryWorkspaceRelativePath(forMeetingId: remainingMeeting.id) == "source/summary.md")
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Source/Summary.md").path))
            #expect(!FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Destination/Summary.md").path))
        }

        @Test
        func movesSharedSummaryOnceWhenAllReferencingMeetingsMove() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let source = try await context.service.createProject(name: "Source", parentProjectId: nil)
            let destination = try await context.service.createProject(name: "Destination", parentProjectId: nil)
            let firstMeeting = try insertMeeting(projectId: source.id, context: context)
            let secondMeeting = try insertMeeting(projectId: source.id, context: context)
            try insertSummary(
                meetingId: firstMeeting.id,
                path: "Source/Summary.md",
                context: context,
                writeFile: true
            )
            try insertSummary(meetingId: secondMeeting.id, path: "Source/Summary.md", context: context)

            try await context.service.deleteProjectHierarchy(
                id: source.id,
                meetingDisposition: .move(to: destination.id)
            )

            #expect(
                try MeetingReadStore(database: context.repository).fetchSummaryWorkspaceRelativePath(forMeetingId: firstMeeting.id)
                    == "Destination/Summary.md"
            )
            #expect(
                try MeetingReadStore(database: context.repository).fetchSummaryWorkspaceRelativePath(forMeetingId: secondMeeting.id)
                    == "Destination/Summary.md"
            )
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Destination/Summary.md").path))
            #expect(!FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Source/Summary.md").path))
        }

        @Test
        func rejectsSummaryNameCollisionWithoutChangingMeeting() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let source = try await context.service.createProject(name: "Source", parentProjectId: nil)
            let destination = try await context.service.createProject(name: "Destination", parentProjectId: nil)
            let meeting = try insertMeeting(projectId: source.id, context: context)
            try insertSummary(
                meetingId: meeting.id,
                path: "Source/Summary.md",
                context: context,
                writeFile: true
            )
            try FileManager.default.createDirectory(
                at: context.workspaceURL.appending(path: "Destination", directoryHint: .isDirectory),
                withIntermediateDirectories: false
            )
            try Data("Existing".utf8).write(
                to: context.workspaceURL.appending(path: "Destination/Summary.md"),
                options: .atomic
            )

            await #expect(throws: ProjectWorkspaceError.summaryFileAlreadyExists("Summary.md")) {
                try await context.service.moveMeeting(id: meeting.id, toProjectId: destination.id)
            }

            let unchangedMeeting = try await context.database.dbQueue.read { db in
                try MeetingRecord.fetchOne(db, key: meeting.id)
            }
            #expect(unchangedMeeting?.projectId == source.id)
            #expect(try MeetingReadStore(database: context.repository)
                .fetchSummaryWorkspaceRelativePath(forMeetingId: meeting.id) == "Source/Summary.md")
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Source/Summary.md").path))
        }

        @Test
        func rejectsDuplicateSummaryNamesInBatchBeforeMovingFiles() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let firstSource = try await context.service.createProject(name: "First", parentProjectId: nil)
            let secondSource = try await context.service.createProject(name: "Second", parentProjectId: nil)
            let destination = try await context.service.createProject(name: "Destination", parentProjectId: nil)
            let firstMeeting = try insertMeeting(projectId: firstSource.id, context: context)
            let secondMeeting = try insertMeeting(projectId: secondSource.id, context: context)
            try insertSummary(
                meetingId: firstMeeting.id,
                path: "First/Summary.md",
                context: context,
                writeFile: true
            )
            try insertSummary(
                meetingId: secondMeeting.id,
                path: "Second/Summary.md",
                context: context,
                writeFile: true
            )

            await #expect(throws: ProjectWorkspaceError.summaryFileAlreadyExists("Summary.md")) {
                try await context.service.moveMeetings(
                    ids: [firstMeeting.id, secondMeeting.id],
                    toProjectId: destination.id
                )
            }

            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "First/Summary.md").path))
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Second/Summary.md").path))
            #expect(!FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Destination/Summary.md").path))
        }

        @Test
        func restoresSummaryWhenMeetingDatabaseUpdateFails() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let source = try await context.service.createProject(name: "Source", parentProjectId: nil)
            let destination = try await context.service.createProject(name: "Destination", parentProjectId: nil)
            let meeting = try insertMeeting(projectId: source.id, context: context)
            try insertSummary(
                meetingId: meeting.id,
                path: "Source/Summary.md",
                context: context,
                writeFile: true
            )
            try await context.database.dbQueue.write { db in
                try db.execute(sql: """
                CREATE TRIGGER fail_meeting_move
                BEFORE UPDATE OF projectId ON meetings
                BEGIN
                    SELECT RAISE(ABORT, 'forced meeting move failure');
                END
                """)
            }

            await #expect(throws: (any Error).self) {
                try await context.service.moveMeeting(id: meeting.id, toProjectId: destination.id)
            }

            let unchangedMeeting = try await context.database.dbQueue.read { db in
                try MeetingRecord.fetchOne(db, key: meeting.id)
            }
            #expect(unchangedMeeting?.projectId == source.id)
            #expect(try MeetingReadStore(database: context.repository)
                .fetchSummaryWorkspaceRelativePath(forMeetingId: meeting.id) == "Source/Summary.md")
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Source/Summary.md").path))
            #expect(!FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Destination/Summary.md").path))
        }

        @Test
        func deletesHierarchyAfterMovingMeetings() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let source = try await context.service.createProject(name: "Source", parentProjectId: nil)
            let child = try await context.service.createProject(name: "Child", parentProjectId: source.id)
            let destination = try await context.service.createProject(name: "Destination", parentProjectId: nil)
            let meeting = try insertMeeting(projectId: child.id, context: context)
            try insertSummary(
                meetingId: meeting.id,
                path: "Source/Child/Summary.md",
                context: context,
                writeFile: true
            )
            try insertSegment(meetingId: meeting.id, context: context)
            try await MeetingWriteStore(database: context.repository).addTag(name: "important", toMeetingId: meeting.id, colorHex: "#FF0000")
            let audioURL = try await insertAudio(meetingId: meeting.id, context: context)

            try await context.service.deleteProjectHierarchy(id: source.id, meetingDisposition: .move(to: destination.id))

            let fetchedMeeting = try await context.database.dbQueue.read { db in
                try MeetingRecord.fetchOne(db, key: meeting.id)
            }
            let fetchedSummary = try MeetingReadStore(database: context.repository).fetchSummary(forMeetingId: meeting.id)
            let workspaceExport = try MeetingReadStore(database: context.repository).fetchSummaryExport(
                forMeetingId: meeting.id,
                type: .workspace
            )
            let summary = try #require(fetchedSummary)
            #expect(fetchedMeeting?.projectId == destination.id)
            #expect(workspaceExport?.workspaceRelativePath == "Destination/Summary.md")
            #expect(try summary.loadDocument().sections.first?.blocks == [.paragraph("Body")])
            #expect(try MeetingReadStore(database: context.repository).fetchSegments(forMeetingId: meeting.id).count == 1)
            #expect(try MeetingReadStore(database: context.repository).fetchTagsForMeeting(id: meeting.id).map(\.name) == ["important"])
            #expect(FileManager.default.fileExists(atPath: audioURL.path))
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Destination/Summary.md").path))
            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: source.id) == nil)
            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: child.id) == nil)
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Source/Child").path))
            #expect(!FileManager.default.fileExists(atPath: context.trashURL.appending(path: "Source").path))
        }

        @Test
        func movingMeetingsRelocatesSummariesOutsideDeletedHierarchy() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let source = try await context.service.createProject(name: "Source", parentProjectId: nil)
            let destination = try await context.service.createProject(name: "Destination", parentProjectId: nil)
            let meeting = try insertMeeting(projectId: source.id, context: context)
            try FileManager.default.createDirectory(
                at: context.workspaceURL.appending(path: "Archive", directoryHint: .isDirectory),
                withIntermediateDirectories: false
            )
            try insertSummary(
                meetingId: meeting.id,
                path: "Archive/Summary.md",
                context: context,
                writeFile: true
            )

            try await context.service.deleteProjectHierarchy(id: source.id, meetingDisposition: .move(to: destination.id))

            let workspaceExport = try MeetingReadStore(database: context.repository).fetchSummaryExport(
                forMeetingId: meeting.id,
                type: .workspace
            )
            #expect(workspaceExport?.workspaceRelativePath == "Destination/Summary.md")
            #expect(!FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Archive/Summary.md").path))
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Destination/Summary.md").path))
        }

        @Test
        func deletesMeetingsAndDependentContentWithHierarchy() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let source = try await context.service.createProject(name: "Source", parentProjectId: nil)
            let meeting = try insertMeeting(projectId: source.id, context: context)
            try insertSummary(
                meetingId: meeting.id,
                path: "Source/Summary.md",
                context: context,
                writeFile: true
            )
            try insertSegment(meetingId: meeting.id, context: context)
            let audioURL = try await insertAudio(meetingId: meeting.id, context: context)

            try await context.service.deleteProjectHierarchy(id: source.id, meetingDisposition: .deleteMeetings)

            let counts = try await context.database.dbQueue.read { db in
                try (
                    MeetingRecord.filter(Column("id") == meeting.id).fetchCount(db),
                    SummaryRecord.filter(Column("meetingId") == meeting.id).fetchCount(db),
                    TranscriptSegmentRecord.filter(Column("meetingId") == meeting.id).fetchCount(db)
                )
            }
            #expect(counts.0 == 0)
            #expect(counts.1 == 0)
            #expect(counts.2 == 0)
            #expect(!FileManager.default.fileExists(atPath: audioURL.path))
            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: source.id) == nil)
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Source/Summary.md").path))
        }

        @Test
        func optionallyMovesTrackedSummaryToTrashWhenDeletingMeetings() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let source = try await context.service.createProject(name: "Source", parentProjectId: nil)
            let meeting = try insertMeeting(projectId: source.id, context: context)
            try insertSummary(
                meetingId: meeting.id,
                path: "Source/Summary.md",
                context: context,
                writeFile: true
            )

            try await context.service.deleteProjectHierarchy(
                id: source.id,
                meetingDisposition: .deleteMeetings,
                deletesSummaryFiles: true
            )

            #expect(!FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Source/Summary.md").path))
            #expect(FileManager.default.fileExists(atPath: context.trashURL.appending(path: "Summary.md").path))
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Source").path))
        }

        @Test
        func deletingProjectRejectsSummaryThroughSymlinkOutsideWorkspace() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let project = try await context.service.createProject(name: "Project", parentProjectId: nil)
            let meeting = try insertMeeting(projectId: project.id, context: context)
            let outsideDirectory = context.rootURL.appending(path: "Outside", directoryHint: .isDirectory)
            let outsideSummary = outsideDirectory.appending(path: "Summary.md")
            try FileManager.default.createDirectory(at: outsideDirectory, withIntermediateDirectories: false)
            try Data("Outside".utf8).write(to: outsideSummary, options: .atomic)
            try FileManager.default.createSymbolicLink(
                at: context.workspaceURL.appending(path: "Project", directoryHint: .isDirectory),
                withDestinationURL: outsideDirectory
            )
            try insertSummary(meetingId: meeting.id, path: "Project/Summary.md", context: context)

            await #expect(throws: ProjectWorkspaceError.invalidMoveDestination) {
                try await context.service.deleteProjectHierarchy(
                    id: project.id,
                    meetingDisposition: .deleteMeetings,
                    deletesSummaryFiles: true
                )
            }

            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: project.id) != nil)
            #expect(FileManager.default.fileExists(atPath: outsideSummary.path))
            #expect(!FileManager.default.fileExists(atPath: context.trashURL.appending(path: "Summary.md").path))
        }

        @Test
        func rejectsDeleteWhileBatchTranscriptionReadsSegmentedAudio() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let project = try await context.service.createProject(name: "Project", parentProjectId: nil)
            let meeting = try insertMeeting(projectId: project.id, context: context)
            let audioURL = try await insertAudio(meetingId: meeting.id, context: context)
            let sessionId = try await context.database.dbQueue.read { db in
                try #require(
                    try UUID.fetchOne(
                        db,
                        sql: "SELECT id FROM recording_sessions WHERE meetingId = ?",
                        arguments: [meeting.id]
                    )
                )
            }
            let store = try RecordingAudioStore(
                metadata: RecordingAudioMetadataStore(database: context.database.dbQueue),
                managedRootURL: context.rootURL.appending(path: "ManagedAudio", directoryHint: .isDirectory)
            )
            let started = AsyncStream<Void>.makeStream()
            let release = AsyncStream<Void>.makeStream()
            let reader = Task {
                try await store.withVerifiedTranscribableSegments(sessionId: sessionId) { _ in
                    started.continuation.yield()
                    for await _ in release.stream {
                        break
                    }
                }
            }
            var startedIterator = started.stream.makeAsyncIterator()
            #expect(await startedIterator.next() != nil)

            await #expect(throws: RecordingAudioStoreError.activeSession) {
                try await context.service.deleteProjectHierarchy(
                    id: project.id,
                    meetingDisposition: .deleteMeetings
                )
            }
            #expect(FileManager.default.fileExists(atPath: audioURL.path))
            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: project.id) != nil)
            #expect(try MeetingReadStore(database: context.repository).fetchMeeting(id: meeting.id) != nil)

            release.continuation.finish()
            try await reader.value
        }

        @Test
        func failedDeleteKeepsDatabaseProjectAndDoesNotTouchDirectories() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let project = try await context.service.createProject(name: "Project", parentProjectId: nil)
            try await context.database.dbQueue.write { db in
                try db.execute(sql: """
                CREATE TRIGGER fail_project_delete
                BEFORE DELETE ON projects
                BEGIN
                    SELECT RAISE(ABORT, 'forced delete failure');
                END
                """)
            }

            await #expect(throws: (any Error).self) {
                try await context.service.deleteProjectHierarchy(id: project.id, meetingDisposition: .deleteMeetings)
            }
            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: project.id)?.name == "Project")
            #expect(!FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Project").path))
            #expect(!FileManager.default.fileExists(atPath: context.trashURL.appending(path: "Project").path))
        }

        @Test
        func restoresAudioWhenProjectDeleteDatabaseUpdateFails() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let project = try await context.service.createProject(name: "Project", parentProjectId: nil)
            let meeting = try insertMeeting(projectId: project.id, context: context)
            let audioURL = try await insertAudio(meetingId: meeting.id, context: context)
            try await context.database.dbQueue.write { db in
                try db.execute(sql: """
                CREATE TRIGGER fail_project_delete_with_audio
                BEFORE DELETE ON projects
                BEGIN
                    SELECT RAISE(ABORT, 'forced delete failure with audio');
                END
                """)
            }

            await #expect(throws: (any Error).self) {
                try await context.service.deleteProjectHierarchy(
                    id: project.id,
                    meetingDisposition: .deleteMeetings
                )
            }
            #expect(FileManager.default.fileExists(atPath: audioURL.path))
            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: project.id) != nil)
            #expect(try await context.database.dbQueue.read { db in
                try MeetingRecord.fetchOne(db, key: meeting.id)
            } != nil)
        }

        @Test
        func reportsAudioRollbackFailureWhenProjectDeleteFails() async throws {
            let rollbackError = CocoaError(.fileWriteNoPermission)
            let context = try makeContext(stagedAudioRestorer: { _ in throw rollbackError })
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let project = try await context.service.createProject(name: "Project", parentProjectId: nil)
            let meeting = try insertMeeting(projectId: project.id, context: context)
            _ = try await insertAudio(meetingId: meeting.id, context: context)
            try await context.database.dbQueue.write { db in
                try db.execute(sql: """
                CREATE TRIGGER fail_project_delete_audio_rollback
                BEFORE DELETE ON projects
                BEGIN
                    SELECT RAISE(ABORT, 'forced delete failure with rollback failure');
                END
                """)
            }

            do {
                try await context.service.deleteProjectHierarchy(
                    id: project.id,
                    meetingDisposition: .deleteMeetings
                )
                Issue.record("Expected project deletion to fail")
            } catch let ProjectWorkspaceError.rollbackFailed(operation, rollback) {
                #expect(operation.contains("forced delete failure"))
                #expect(rollback == rollbackError.localizedDescription)
            } catch {
                Issue.record("Unexpected error: \(error)")
            }
            #expect(try ProjectStore(dbQueue: context.repository).fetchProject(id: project.id) != nil)
            #expect(try await context.database.dbQueue.read { db in
                try MeetingRecord.fetchOne(db, key: meeting.id)
            } != nil)
        }

        @Test
        func restoresFolderAndSummaryWhenDeleteAfterMeetingMoveFails() async throws {
            let context = try makeContext()
            defer { try? FileManager.default.removeItem(at: context.rootURL) }

            let source = try await context.service.createProject(name: "Source", parentProjectId: nil)
            let destination = try await context.service.createProject(name: "Destination", parentProjectId: nil)
            let meeting = try insertMeeting(projectId: source.id, context: context)
            try insertSummary(
                meetingId: meeting.id,
                path: "Source/Summary.md",
                context: context,
                writeFile: true
            )
            try await context.database.dbQueue.write { db in
                try db.execute(sql: """
                CREATE TRIGGER fail_project_delete_after_move
                BEFORE DELETE ON projects
                BEGIN
                    SELECT RAISE(ABORT, 'forced delete failure after move');
                END
                """)
            }

            await #expect(throws: (any Error).self) {
                try await context.service.deleteProjectHierarchy(
                    id: source.id,
                    meetingDisposition: .move(to: destination.id)
                )
            }

            let unchangedMeeting = try await context.database.dbQueue.read { db in
                try MeetingRecord.fetchOne(db, key: meeting.id)
            }
            #expect(unchangedMeeting?.projectId == source.id)
            #expect(try MeetingReadStore(database: context.repository)
                .fetchSummaryWorkspaceRelativePath(forMeetingId: meeting.id) == "Source/Summary.md")
            #expect(FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Source/Summary.md").path))
            #expect(!FileManager.default.fileExists(atPath: context.workspaceURL.appending(path: "Destination/Summary.md").path))
            #expect(!FileManager.default.fileExists(atPath: context.trashURL.appending(path: "Source").path))
        }
    }

    private extension ProjectWorkspaceServiceTests {
        @Test
        func meetingMoveResolvesFilesOffMainActor() async throws {
            let calls = Mutex(0)
            let context = try makeContext(summaryFileResolver: { path, root in
                #expect(!Thread.isMainThread)
                calls.withLock { $0 += 1 }
                return try ProjectDomainService.resolveSummaryFile(storedRelativePath: path, workspaceURL: root)
            })
            defer { try? FileManager.default.removeItem(at: context.rootURL) }
            let source = try await context.service.createProject(name: "Source", parentProjectId: nil)
            let destination = try await context.service.createProject(name: "Destination", parentProjectId: nil)
            let meeting = try insertMeeting(projectId: source.id, context: context)
            try insertSummary(meetingId: meeting.id, path: "Source/summary.md", context: context, writeFile: true)
            try await context.service.moveMeeting(id: meeting.id, toProjectId: destination.id)
            #expect(calls.withLock { $0 } > 0)
        }

        private func makeContext(
            summaryFileResolver: @escaping ProjectWorkspaceService.SummaryFileResolver =
                ProjectDomainService.resolveSummaryFile,
            stagedAudioRestorer: @escaping ProjectWorkspaceService.StagedAudioRestorer =
                BatchAudioCleanupService.restoreStagedFiles,
            usesExportFolder: Bool = true
        ) throws -> ProjectWorkspaceTestContext {
            let rootURL = FileManager.default.temporaryDirectory
                .appending(path: UUID().uuidString, directoryHint: .isDirectory)
            let workspaceURL = rootURL.appending(path: "Workspace", directoryHint: .isDirectory)
            let trashURL = rootURL.appending(path: "Trash", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: workspaceURL, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: trashURL, withIntermediateDirectories: true)

            let database = try AppDatabaseManager(path: ":memory:")
            let repository = database.dbQueue
            let workspace = WorkspaceRecord(
                id: .v7(),
                path: usesExportFolder ? workspaceURL.path : nil,
                name: "Test Workspace",
                createdAt: .now,
                lastOpenedAt: .now
            )
            try WorkspaceStore(database: repository).insertWorkspace(workspace)
            let service = ProjectWorkspaceService(
                database: repository,
                workspace: workspace,
                managedAudioRootURL: rootURL.appending(path: "ManagedAudio", directoryHint: .isDirectory),
                trashHandler: { sourceURL in
                    let destinationURL = trashURL.appending(path: sourceURL.lastPathComponent, directoryHint: .isDirectory)
                    try FileManager.default.moveItem(at: sourceURL, to: destinationURL)
                    return destinationURL
                },
                summaryFileResolver: summaryFileResolver,
                stagedAudioRestorer: stagedAudioRestorer
            )
            return ProjectWorkspaceTestContext(
                rootURL: rootURL,
                workspaceURL: workspaceURL,
                trashURL: trashURL,
                database: database,
                repository: repository,
                workspace: workspace,
                service: service
            )
        }

        private func insertMeeting(
            projectId: UUID,
            context: ProjectWorkspaceTestContext
        ) throws -> MeetingRecord {
            let meeting = MeetingRecord(
                id: .v7(),
                workspaceId: context.workspace.id,
                projectId: projectId,
                name: "Meeting",
                createdAt: .now,
                updatedAt: .now
            )
            try context.database.dbQueue.write { db in try meeting.insert(db) }
            return meeting
        }

        private func insertSummary(
            meetingId: UUID,
            path: String,
            context: ProjectWorkspaceTestContext,
            writeFile: Bool = false
        ) throws {
            try MeetingWriteStore(database: context.repository).upsertSummary(
                SummaryContent(
                    meetingId: meetingId,
                    title: "Summary",
                    document: SummaryDocument(
                        title: "Summary",
                        sections: [SummarySection(id: .v7(), heading: "Summary", blocks: [.paragraph("Body")])]
                    ).databaseJSONString(),
                    createdAt: .now
                )
            )
            try MeetingWriteStore(database: context.repository).updateSummaryWorkspaceRelativePath(
                forMeetingId: meetingId,
                relativePath: path
            )
            if writeFile {
                let fileURL = context.workspaceURL.appending(path: path)
                try FileManager.default.createDirectory(
                    at: fileURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try Data("Summary".utf8).write(to: fileURL, options: .atomic)
            }
        }

        private func insertSegment(
            meetingId: UUID,
            context: ProjectWorkspaceTestContext
        ) throws {
            try context.database.dbQueue.write { db in
                try TranscriptContent(
                    id: .v7(),
                    meetingId: meetingId,
                    startTime: .now,
                    text: "Transcript",
                    isConfirmed: true
                ).insert(db)
            }
        }

        private func insertAudio(
            meetingId: UUID,
            context: ProjectWorkspaceTestContext
        ) async throws -> URL {
            let now = Date.now
            let session = RecordingSessionRecord(
                id: .v7(),
                meetingId: meetingId,
                startedAt: now,
                endedAt: now,
                duration: 1,
                offsetSeconds: 0,
                createdAt: now,
                updatedAt: now
            )
            try await context.database.dbQueue.write { db in
                try session.insert(db)
            }
            let configuration = RecordingAudioStore.Configuration(
                targetSegmentDuration: .seconds(60),
                maximumFinalizingSegmentCountPerSource: 2,
                maximumActiveSegmentDuration: .seconds(600),
                maximumActiveSegmentByteCount: 64 * 1024 * 1024,
                minimumAvailableCapacity: 0,
                capacityCheckInterval: .seconds(5)
            )
            let managedRootURL = context.rootURL.appending(path: "ManagedAudio", directoryHint: .isDirectory)
            let recorder = try BatchAudioRecordingSession(
                metadata: RecordingAudioMetadataStore(database: context.database.dbQueue),
                managedRootURL: managedRootURL,
                meetingId: meetingId,
                recordingSessionId: session.id,
                recordingStartTime: now,
                sampleRate: 16000,
                configuration: configuration
            )
            let writer = try await recorder.beginRange(
                source: .microphone,
                locale: Locale(identifier: "ja_JP"),
                at: now
            )
            let buffer = try #require(
                AVAudioPCMBuffer(pcmFormat: recorder.targetFormat, frameCapacity: 160)
            )
            buffer.frameLength = 160
            writer.appendBuffer(buffer)
            try await recorder.finish()
            let audioSegment = try await context.database.dbQueue.read { db in
                try #require(
                    try RecordingAudioSegmentRecord
                        .filter(Column("recordingSessionId") == session.id)
                        .fetchOne(db)
                )
            }
            return managedRootURL.appending(path: audioSegment.finalRelativePath)
        }
    }
#endif
