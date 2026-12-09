import DahliaFoundation
import DahliaStorage
import Foundation
@testable import Dahlia
@testable import DahliaAI
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct UserProfileTests {
        @Test
        func savedProfileLoadsUntilTheUserChoosesAFile() async throws {
            let suite = "UserProfileTests.\(UUID.v7())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let root = URL.temporaryDirectory.appending(path: "UserProfileTests-\(UUID.v7())")
            defer { try? FileManager.default.removeItem(at: root) }
            let locator = PiAgentDirectoryLocator(applicationSupportURL: root)
            #expect(await UserProfile.read(UserProfile.url(defaults: PreferencesAccess(defaults: defaults), locator: locator)).isEmpty)
            try await UserProfile.save("名前: 島内", locator: locator)
            #expect(UserProfile.managedURL(locator: locator).lastPathComponent == "profile.md")
            #expect(await UserProfile.read(UserProfile.url(defaults: PreferencesAccess(defaults: defaults), locator: locator)) == "名前: 島内")
            let file = root.appending(path: ".vibe/profile")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "name: Shimauchi".write(to: file, atomically: true, encoding: .utf8)
            defaults.set(file.path, forKey: UserProfile.filePathKey())
            #expect(await UserProfile.read(UserProfile.url(defaults: PreferencesAccess(defaults: defaults), locator: locator)) == "name: Shimauchi")
            // A moved file reads as no profile instead of failing.
            try FileManager.default.removeItem(at: file)
            #expect(await UserProfile.read(UserProfile.url(defaults: PreferencesAccess(defaults: defaults), locator: locator)).isEmpty)
            defaults.set("", forKey: UserProfile.filePathKey())
            #expect(await UserProfile.read(UserProfile.url(defaults: PreferencesAccess(defaults: defaults), locator: locator)) == "名前: 島内")
        }

        @Test
        func selectedPathKeepsItsTrailingWhitespace() async throws {
            let suite = "UserProfileTests.\(UUID.v7())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let root = URL.temporaryDirectory.appending(path: "UserProfileTests-\(UUID.v7())")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let selected = root.appending(path: "profile ")
            try "Selected".write(to: selected, atomically: true, encoding: .utf8)
            try "Wrong file".write(to: root.appending(path: "profile"), atomically: true, encoding: .utf8)
            defaults.set(selected.path, forKey: UserProfile.filePathKey())
            let resolved = UserProfile.url(defaults: PreferencesAccess(defaults: defaults))
            #expect(resolved == selected)
            #expect(await UserProfile.read(resolved) == "Selected")
        }

        @Test
        func fileSelectionSavesOnlyAfterConfirmationAndStaysManagedOnFailure() async {
            let writes = ProfileWrites()
            let model = UserProfileSettingsModel(read: { _ in "Saved" }, write: { try await writes.write($0) })
            let managed = UserProfile.managedURL()
            await model.load(managed)
            model.text = "Draft"
            #expect(await model.selectFile(nil) == nil)
            #expect(await writes.contents.isEmpty)
            #expect(model.text == "Draft" && model.savedText == "Saved")
            let external = URL(filePath: "/external/profile")
            #expect(await model.selectFile(external) == nil)
            #expect(model.loadedURL == managed && model.savedText == "Saved")
            #expect(await model.selectFile(external) == external)
            #expect(model.savedText == "Draft")
            #expect(await writes.contents == ["Draft", "Draft"])
        }

        @Test
        func chatReadsTheProfileBesideItsAgentsWhenItStarts() async throws {
            let fixture = try ChatSessionEngineTests.fixture { transport in
                await transport.emit(TestPiTransport.assistantEnd("Done"))
                await transport.emit(TestPiTransport.settled())
            }
            try await UserProfile.save("島内 一郎（しまうち いちろう）", locator: PiAgentDirectoryLocator(applicationSupportURL: fixture.pi.rootURL))
            let thread = try await fixture.chat.startThread(model: nil, effort: "medium")
            let lease = await fixture.chat.acquireThreadLease(threadID: thread.id)
            let turn = try await fixture.chat.beginTurn(
                threadID: thread.id, inputs: [.text("Hello")], model: nil, effort: "medium", approvalMethod: .ask
            )
            for try await _ in turn.events {}
            let launch = try #require(fixture.pi.launches.all.first { $0.mode == .chat })
            let appended = launch.arguments.indices.filter { launch.arguments[$0] == "--append-system-prompt" }
                .map { fixture.pi.launches.promptText(for: launch.arguments[$0 + 1]) }
            let expectedProfile = try #require(UserProfile.prompt("島内 一郎（しまうち いちろう）"))
            #expect(appended.filter { $0.contains("# About the user") } == [expectedProfile])
            #expect(!launch.arguments.contains { $0.contains("島内") })
            let reviewArguments = try #require(await fixture.chat.sessions[thread.id]?.reviewArguments)
            #expect(!reviewArguments.contains { $0.contains("# About the user") || $0.contains("島内") || $0.contains("dahlia-prompts-") })
            let snapshot = AgentLearningEngine.ReviewSnapshot(conversation: "Hello", arguments: reviewArguments, environment: [:], memoryPrompt: nil)
            let encoded = try String(decoding: JSONEncoder().encode(snapshot), as: UTF8.self)
            #expect(!encoded.contains("# About the user") && !encoded.contains("島内") && !encoded.contains("dahlia-prompts-"))
            #expect(await fixture.chatTransport.command("prompt")["message"]?.stringValue == "Hello")
            await fixture.chat.releaseThreadLease(threadID: thread.id, leaseID: lease)
        }

        @Test
        func blankProfileAddsNoPrompt() throws {
            #expect(UserProfile.prompt(nil) == nil)
            #expect(UserProfile.prompt(" \n\t") == nil)
            let prompt = try #require(UserProfile.prompt("/Users/me/.vibe/profile"))
            #expect(prompt.hasPrefix("# About the user\n"))
            #expect(prompt.hasSuffix("\n\n/Users/me/.vibe/profile"))
        }

        @Test(arguments: [false, true])
        func obsoleteLoadsCannotReplaceTheManagedEditor(cancel: Bool) async {
            let gate = ProfileReadGate()
            let managed = UserProfile.managedURL()
            let external = URL(filePath: "/external/profile")
            let model = UserProfileSettingsModel(read: { url in
                if url == external { return await gate.read() }
                return "Managed"
            })
            let first = Task { await model.load(external) }
            var entered = gate.entered.makeAsyncIterator()
            _ = await entered.next()
            #expect(model.isLoading)
            #expect(model.loadedURL == nil)
            if cancel { first.cancel() }
            await model.load(managed)
            model.text = "User edit"
            await gate.finish()
            await first.value
            #expect(model.text == "User edit")
            #expect(model.savedText == "Managed")
            #expect(model.loadedURL == managed)
            #expect(!model.isLoading)
        }

        @Test
        func cancelledLoadCannotPublishOrSaveAnIncompleteEditor() async {
            let gate = ProfileReadGate()
            let model = UserProfileSettingsModel(read: { _ in await gate.read() })
            let load = Task { await model.load(UserProfile.managedURL()) }
            var entered = gate.entered.makeAsyncIterator()
            _ = await entered.next()
            load.cancel()
            await gate.finish()
            await load.value
            #expect(model.loadedURL == nil)
            #expect(model.isLoading)
            #expect(model.text.isEmpty)
            #expect(await model.save())
        }

        @Test
        func savingRetainsFailedEditsForRetryAndNeverWritesAnExternalFile() async {
            let writes = ProfileWrites()
            let model = UserProfileSettingsModel(read: { _ in "Saved" }, write: { try await writes.write($0) })
            await model.load(UserProfile.managedURL())
            model.text = "Edited"
            #expect(await model.save() == false)
            #expect(model.text == "Edited")
            #expect(model.savedText == "Saved")
            #expect(model.error != nil)
            #expect(await model.save())
            #expect(model.savedText == "Edited")
            #expect(model.error == nil)
            await model.load(URL(filePath: "/external/profile"))
            model.text = "Must not be saved"
            #expect(await model.save())
            #expect(await writes.contents == ["Edited", "Edited"])
        }

        @Test
        func summaryGenerationReadsProfileOnceAndSendsItsOriginalText() async throws {
            let valid = #"{"title":"Complete","sections":[{"heading":"Decisions","blocks":[{"type":"paragraph","content":{"text":"Ship next week"}}]}]}"#
            let pi = TestPiRuntime.generating(models: [TestPiTransport.model(provider: "openai", id: "primary")], reply: valid)
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let profile = "  島内（しまうち）\n\n"
            let settings = SummaryGenerationSettings(
                modelID: "openai/primary", reasoningEffort: "medium", detailLevelInstruction: "Detailed", languageDisplayName: "English"
            )
            _ = try await SummaryService.generateSummary(
                promptContext: .init(meetingId: .v7(), recordedAt: .now, calendarEvent: nil, projectName: nil, projectDescription: nil),
                transcriptText: "We decided to ship next week.", generationSettings: settings, runtime: pi.service,
                userProfile: { profile }
            )
            let launch = try #require(pi.launches.all.first { $0.mode == .summary })
            let index = try #require(launch.arguments.firstIndex(of: "--system-prompt"))
            #expect(!launch.arguments.contains { $0.contains(profile) })
            #expect(try pi.launches.promptText(for: launch.arguments[index + 1]).contains(#require(UserProfile.prompt(profile))))
            #expect(!FileManager.default.fileExists(atPath: launch.arguments[index + 1]))
        }

        @Test
        func summaryIncludesTheProfileVerbatimWithoutReadingItDuringSettingsCapture() throws {
            let suite = "UserProfileTests.\(UUID.v7())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Test", createdAt: .now, lastOpenedAt: .now)
            let settings = SummaryGenerationSettings.current(workspace: workspace, defaults: defaults)
            let profile = "  島内（しまうち）\n\n"
            let prompt = SummaryService.summaryGenerationInstructions(generationSettings: settings, userProfile: profile)
            #expect(try prompt.contains(#require(UserProfile.prompt(profile))))
            #expect(try #require(UserProfile.prompt(profile)).hasSuffix(profile))
            #expect(!SummaryService.summaryGenerationInstructions(generationSettings: settings).contains("# About the user"))
        }
    }

    private actor ProfileReadGate {
        nonisolated let entered: AsyncStream<Void>
        private let events: AsyncStream<Void>.Continuation
        private var continuation: CheckedContinuation<String, Never>?
        init() { (entered, events) = AsyncStream.makeStream() }
        func read() async -> String {
            await withCheckedContinuation {
                continuation = $0
                events.yield(())
            }
        }

        func finish() { continuation?.resume(returning: "Old external contents")
            continuation = nil
        }
    }

    private actor ProfileWrites {
        private(set) var contents: [String] = []
        func write(_ text: String) throws {
            contents.append(text)
            if contents.count == 1 { throw CocoaError(.fileWriteNoPermission) }
        }
    }
#endif
