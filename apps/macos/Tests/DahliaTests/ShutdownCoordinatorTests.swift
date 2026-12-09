#if canImport(Testing)
    import Testing
    @testable import Dahlia
    @testable import DahliaUI

    @MainActor
    struct ShutdownCoordinatorTests {
        enum Failure: Error { case save }

        @Test
        func preservesOrderAndDoesNotRepeatCompletedShutdown() async {
            var events: [String] = []
            let coordinator = ShutdownCoordinator(
                saveDocuments: { events.append("documents") },
                prepareStartup: { events.append("startup") },
                drainServices: { events.append("drain")
                    return nil
                },
                stopServices: { events.append("services") },
                stopRuntime: { events.append("runtime") },
                cancelTermination: { events.append("cancel") }
            )
            #expect(await coordinator.shutdown() == nil)
            #expect(await coordinator.shutdown() == nil)
            #expect(events == ["documents", "startup", "drain", "services", "runtime"])
        }

        @Test
        func failedDocumentSaveStopsShutdownAndCanBeRetried() async {
            var fail = true
            var events: [String] = []
            let coordinator = ShutdownCoordinator(
                saveDocuments: { events.append("documents")
                    if fail { throw Failure.save }
                },
                prepareStartup: { events.append("startup") },
                drainServices: { events.append("drain")
                    return nil
                },
                stopServices: { events.append("services") },
                stopRuntime: { events.append("runtime") },
                cancelTermination: { events.append("cancel") }
            )
            #expect(await coordinator.shutdown() == .documents)
            #expect(events == ["documents"])
            fail = false
            #expect(await coordinator.shutdown() == nil)
            #expect(events == ["documents", "documents", "startup", "drain", "services", "runtime"])
        }

        @Test
        func failedDurableDrainResumesAppWithoutStoppingPi() async {
            var events: [String] = []
            let coordinator = ShutdownCoordinator(
                saveDocuments: { events.append("documents") },
                prepareStartup: { events.append("startup") },
                drainServices: { events.append("drain")
                    return "pending transcript"
                },
                stopServices: { events.append("services") },
                stopRuntime: { events.append("runtime") },
                cancelTermination: { events.append("cancel") }
            )
            #expect(await coordinator.shutdown() == .services("pending transcript"))
            #expect(events == ["documents", "startup", "drain", "cancel"])
        }

        @Test
        func overlappingRequestsShareOneDrain() async {
            let (started, didStart) = AsyncStream<Void>.makeStream()
            let (release, resume) = AsyncStream<Void>.makeStream()
            var saves = 0
            let coordinator = ShutdownCoordinator(
                saveDocuments: {
                    saves += 1
                    didStart.yield(())
                    didStart.finish()
                    for await _ in release {
                        break
                    }
                },
                prepareStartup: {}, drainServices: { nil }, stopServices: {}, stopRuntime: {}, cancelTermination: {}
            )
            let first = Task { await coordinator.shutdown() }
            for await _ in started {
                break
            }
            let second = Task { await coordinator.shutdown() }
            resume.yield(())
            resume.finish()
            #expect(await first.value == nil)
            #expect(await second.value == nil)
            #expect(saves == 1)
        }
    }
#endif
