#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import Testing

    struct WorkspaceMutationLockTests {
        @Test(arguments: [false, true])
        func operationErrorsNeverBypassOrRetryTheLock(readOnlyRoot: Bool) throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer {
                try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
                try? FileManager.default.removeItem(at: folder)
            }
            let workspaceID = UUID.v7()
            try DahliaWorkspaceMutationLock.withLock(workspaceURL: folder, workspaceID: workspaceID) {}
            if readOnlyRoot {
                try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
                #expect(!FileManager.default.isWritableFile(atPath: folder.path))
            }
            var attempts = 0
            let operation: () throws -> Void = {
                attempts += 1
                #expect(throws: DahliaWorkspaceMutationLockError.busy) {
                    try DahliaWorkspaceMutationLock.withLock(workspaceURL: folder, workspaceID: workspaceID) {}
                }
                throw POSIXError(.EIO)
            }
            #expect(throws: POSIXError(.EIO)) {
                try DahliaWorkspaceMutationLock.withOptionalOutputLock(workspaceURL: folder, workspaceID: workspaceID, operation: operation)
            }
            #expect(attempts == 1)
            // The error also releases the descriptor's lock for the next caller.
            try DahliaWorkspaceMutationLock.withLock(workspaceURL: folder, workspaceID: workspaceID) {}
        }
    }
#endif
