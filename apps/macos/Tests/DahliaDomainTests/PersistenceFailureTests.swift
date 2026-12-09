#if canImport(Testing)
    import Foundation
    import GRDB
    import Testing
    @testable import DahliaDomain

    struct PersistenceFailureTests {
        @Test(arguments: [ResultCode.SQLITE_BUSY, .SQLITE_LOCKED])
        func lockContentionCanBeRetried(code: ResultCode) {
            #expect(PersistenceFailure.classify(DatabaseError(resultCode: code)) == .busy)
        }

        @Test
        func otherDatabaseFailuresAreNotReportedAsRetryableLocks() {
            #expect(PersistenceFailure.classify(DatabaseError(resultCode: .SQLITE_CORRUPT)) == .unavailable)
            #expect(PersistenceFailure.classify(CocoaError(.fileReadNoSuchFile)) == nil)
        }
    }
#endif
