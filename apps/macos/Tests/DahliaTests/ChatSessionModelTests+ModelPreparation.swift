#if canImport(Testing)
    import Testing
    @testable import Dahlia
    @testable import DahliaUI

    extension ChatSessionModelTests {
        @Test(arguments: [false, true], [false, true])
        func modelLoadingKeepsOperationErrors(catalogFails: Bool, errorBeforeLoading: Bool) async throws {
            let service = TestChatService(
                mode: .complete, delaysModels: true,
                modelErrors: catalogFails ? [.invalidProtocolResponse] : []
            )
            let session = ChatSessionController(service: service, settings: TestChatFixtures.appSettings())
            if errorBeforeLoading { session.errorMessage = "Submission failed" }
            let loading = Task { await session.prepare() }
            try #require(await pollUntil { await service.modelsWaitingCount == 1 })
            if !errorBeforeLoading { session.errorMessage = "Submission failed" }
            await service.resumeDelayedModels()
            await loading.value
            #expect(session.errorMessage == "Submission failed")
            #expect(session.composer.models.isEmpty == catalogFails)
        }

        @Test
        func recoveredModelCatalogClearsItsConnectionError() async {
            let service = TestChatService(mode: .complete, modelErrors: [.invalidProtocolResponse])
            let session = ChatSessionController(service: service, settings: TestChatFixtures.appSettings())
            await session.restore()
            #expect(session.composer.models.isEmpty)
            #expect(session.errorMessage != nil)

            await session.restore()

            #expect(!session.composer.models.isEmpty)
            #expect(session.errorMessage == nil)
            #expect(await service.modelListings == 2)
        }
    }
#endif
