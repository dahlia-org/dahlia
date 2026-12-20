import DahliaFoundation
@testable import DahliaDomain
@testable import DahliaUI
#if canImport(Testing)
    import AppKit
    import SwiftUI
    import Testing

    @MainActor
    struct ChatComposerBehaviorTests {
        @Test(arguments: [ChatDeliveryMode.queue, .steer], [false, true])
        func commandUsesTheOppositeOfTheSavedBehavior(mode: ChatDeliveryMode, commandPressed: Bool) async throws {
            let settings = TestChatFixtures.appSettings()
            settings.chatDeliveryMode = mode
            let service = TestChatService(mode: .blockBeforeOutput)
            let session = ChatSessionController(service: service, settings: settings)
            session.composer.draft = "Start"
            session.sendDraft()
            try #require(await pollUntil { session.turnControl.activeTurnID != nil })
            session.composer.draft = "Follow-up"
            session.sendDraft(commandPressed: commandPressed)
            if mode.resolved(commandPressed: commandPressed) == .queue {
                #expect(session.turnControl.pendingManualInputs.map(\.text) == ["Follow-up"])
                #expect(await service.steeredTextBlocks.isEmpty)
            } else {
                try #require(await pollUntil { await service.steeredTextBlocks.count == 1 })
                #expect(await service.steeredTextBlocks == [["Follow-up"]])
            }
            session.stop()
            try #require(await pollUntil { !session.hasPendingGenerationWork })
        }

        @Test
        func savedBehaviorDefaultsToQueueAndIsSharedByNewSessions() throws {
            let suite = "CodexChatComposerBehaviorTests.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let settings = AppSettings(generalDefaults: defaults)
            #expect(settings.chatDeliveryMode == .queue)
            settings.chatDeliveryMode = .steer
            #expect(defaults.string(forKey: AppPreferences.chatDeliveryModeUserDefaultsKey) == "steer")
            let restored = AppSettings(generalDefaults: defaults)
            let session = ChatSessionController(service: TestChatService(mode: .complete), settings: restored)
            #expect(session.deliveryMode == .steer)
            settings.chatDeliveryMode = .queue
            #expect(session.deliveryMode == .queue)
        }

        @Test(arguments: [CGFloat(320), 900])
        func shortQueuedMessagesStayCompact(width: CGFloat) throws {
            let session = ChatSessionController(service: TestChatService(mode: .complete), settings: TestChatFixtures.appSettings())
            let input = ChatManualSubmission(deliveryMode: .queue, text: "Short", images: [])
            let host = NSHostingView(rootView: ChatQueuedInputRow(session: session, input: input)
                .frame(width: width, height: 160, alignment: .top)
                .environment(\.colorScheme, .light)
                .background(.white))
            host.frame = CGRect(x: 0, y: 0, width: width, height: 160)
            host.layoutSubtreeIfNeeded()
            let bitmap = try snapshot(host)
            var leftmost = bitmap.pixelsWide
            for y in 0 ..< bitmap.pixelsHigh {
                for x in 0 ..< bitmap.pixelsWide {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                    if min(color.redComponent, color.greenComponent, color.blueComponent) < 0.9 {
                        leftmost = min(leftmost, x)
                    }
                }
            }
            #expect(leftmost < bitmap.pixelsWide)
            #expect(CGFloat(leftmost) / CGFloat(bitmap.pixelsWide) > (width > 500 ? 0.65 : 0.2))
            if let directory = ProcessInfo.processInfo.environment["DAHLIA_CHAT_COMPOSER_SNAPSHOTS"] {
                let data = try #require(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: directory).appending(path: "queued-\(Int(width)).png"))
            }
        }

        @Test
        func commandStateChangesTheVisibleIconAndSavedPreferenceReversesIt() async throws {
            let suite = "CodexChatComposerModifierTests.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let session = ChatSessionController(service: TestChatService(mode: .complete), settings: AppSettings(generalDefaults: defaults))
            session.turnControl.isGenerating = true
            session.composer.draft = "Follow-up"
            func button(commandPressed: Bool) -> some View {
                ChatSendButton(session: session, isCommandPressed: commandPressed)
                    .environment(session.settings.preferences)
                    .environment(\.colorScheme, .light)
                    .frame(width: 60, height: 60)
                    .background(.white)
            }
            let host = NSHostingView(rootView: button(commandPressed: false))
            host.frame = CGRect(x: 0, y: 0, width: 60, height: 60)
            let queue = try #require(snapshot(host).tiffRepresentation)
            host.rootView = button(commandPressed: true)
            let steer = try #require(snapshot(host).tiffRepresentation)
            #expect(steer != queue)
            host.rootView = button(commandPressed: false)
            #expect(try snapshot(host).tiffRepresentation == queue)
            defaults.set("steer", forKey: AppPreferences.chatDeliveryModeUserDefaultsKey)
            try #require(await pollUntil { (try? snapshot(host).tiffRepresentation) == steer })
            host.rootView = button(commandPressed: true)
            #expect(try snapshot(host).tiffRepresentation == queue)
            session.composer.draft = ""
            let stop = try #require(snapshot(host).tiffRepresentation)
            #expect(stop != queue)
            #expect(stop != steer)
            host.rootView = button(commandPressed: false)
            #expect(try snapshot(host).tiffRepresentation == stop)
        }

        @Test
        func reconnectingKeepsTheStopActionVisibleWithADraft() throws {
            let session = ChatSessionController(service: TestChatService(mode: .complete), settings: TestChatFixtures.appSettings())
            session.turnControl.isGenerating = true
            let view = ChatSendButton(session: session, isCommandPressed: false)
                .environment(session.settings.preferences)
                .environment(\.colorScheme, .light)
                .frame(width: 60, height: 60)
                .background(.white)
            let host = NSHostingView(rootView: view)
            host.frame = CGRect(x: 0, y: 0, width: 60, height: 60)
            let stop = try #require(snapshot(host).tiffRepresentation)
            session.composer.draft = "Follow-up"
            session.turnControl.isReauthenticating = true
            #expect(try snapshot(host).tiffRepresentation == stop)
            session.turnControl.isReauthenticating = false
            #expect(try snapshot(host).tiffRepresentation != stop)
            #expect(session.composer.draft == "Follow-up")
        }

        @Test
        func errorRecoveryCanDisableRetryWithoutChangingTheSettingsActions() throws {
            let suite = "ChatRecoveryButtonTests.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let settings = AppSettings(generalDefaults: defaults)
            let navigation = MainWindowNavigation(settingsDefaults: defaults)
            func view(retryEnabled: Bool) -> some View {
                ChatErrorView(message: "Sign-in required", onRetry: {}, isRetryEnabled: retryEnabled)
                    .environment(navigation)
                    .environment(settings.preferences)
                    .environment(\.colorScheme, .light)
                    .frame(width: 700, height: 120)
                    .background(.white)
            }
            let host = NSHostingView(rootView: view(retryEnabled: true))
            host.frame = CGRect(x: 0, y: 0, width: 700, height: 120)
            let enabled = try #require(snapshot(host).tiffRepresentation)
            host.rootView = view(retryEnabled: false)
            #expect(try snapshot(host).tiffRepresentation != enabled)
            host.rootView = view(retryEnabled: true)
            #expect(try snapshot(host).tiffRepresentation == enabled)
        }

        private func snapshot(_ host: NSView, in region: CGRect? = nil) throws -> NSBitmapImageRep {
            host.layoutSubtreeIfNeeded()
            let bounds = region ?? host.bounds
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: bounds))
            host.cacheDisplay(in: bounds, to: bitmap)
            return bitmap
        }
    }
#endif
