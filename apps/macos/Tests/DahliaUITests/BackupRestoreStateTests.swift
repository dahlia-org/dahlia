#if canImport(Testing)
    import DahliaDomain
    import Testing
    @testable import DahliaUI

    @MainActor
    struct BackupRestoreStateTests {
        @Test
        func preparationBelongsToOneServiceGraphAndCanBeRetriedAfterFailure() {
            let settings = AppSettings()
            let other = AppSettings()
            let fence = settings.restoreState
            #expect(fence === settings.restoreState)
            #expect(fence.beginPreparation())
            #expect(!fence.beginPreparation())
            #expect(!other.restoreState.isPreparing)
            fence.cancelPreparation()
            #expect(!settings.restoreState.isPreparing)
            #expect(fence.beginPreparation())
        }
    }
#endif
