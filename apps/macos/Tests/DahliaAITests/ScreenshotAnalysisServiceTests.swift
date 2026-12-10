import CoreGraphics
import DahliaFoundation
import Foundation
@testable import DahliaAI
@testable import DahliaDomain
#if canImport(Testing)
    import Testing

    @MainActor
    struct ScreenshotAnalysisServiceTests {
        @Test(arguments: ["openai", "legacy.cloud.databricks.com"])
        func invalidCaptionUsesTheConfiguredFallbackWithTheSameImage(fallbackProvider: String) async throws {
            let screenshotID = UUID.v7()
            let log = TestPiTransportLog()
            let pi = TestPiRuntime.generating(
                models: [
                    TestPiTransport.model(provider: "openai", id: "primary"),
                    TestPiTransport.model(provider: fallbackProvider, id: "fallback"),
                ],
                replyForModel: { model in
                    let caption = model == "openai/primary" ? "   " : "A chart"
                    return #"{"screenshots":[{"screenshot_id":"\#(screenshotID)","ocr_text":"Revenue","caption":"\#(caption)"}]}"#
                }, log: log
            )
            let result = try await ScreenshotAnalysisService(runtime: pi.service).analyze([
                .init(
                    id: screenshotID,
                    imageData: Data([1]),
                    mimeType: "image/png",
                    model: "openai/primary",
                    fallbackModel: "\(fallbackProvider)/fallback"
                ),
            ])

            #expect(result.first?.caption == "A chart")
            #expect(pi.argument(after: "--model") == "\(fallbackProvider)/fallback")
            #expect(pi.argument(after: "--thinking") == "low")
            let transports = log.all
            try #require(transports.count == 3)
            let primary = await transports[1].command("prompt")
            let fallback = await transports[2].command("prompt")
            #expect(primary["images"] == fallback["images"])
        }

        @Test(arguments: [
            "old.cloud.databricks.com/system.ai.claude-haiku-5-5", "gone.cloud.databricks.com/system.ai.claude-haiku-5-5", "claude-haiku-5-5",
        ])
        func unusableSavedModelRunsOnAnotherProvidersModel(saved: String) async throws {
            // A model chosen before an upgrade or a sign-out: listed with a signed-out provider, or no longer listed.
            let screenshotID = UUID.v7()
            let pi = TestPiRuntime.generating(
                models: [
                    TestPiTransport.model(provider: "old.cloud.databricks.com", id: "system.ai.claude-haiku-5-5"),
                    TestPiTransport.model(provider: "openai", id: "gpt-6-luna"),
                ],
                messageForModel: { model in
                    model?.hasPrefix("old.cloud.databricks.com/") == true
                        ? TestPiTransport.assistantEnd(
                            "", stopReason: "error", errorMessage: "No API key for \(model ?? "")", provider: "old.cloud.databricks.com"
                        )
                        : TestPiTransport.assistantEnd(
                            #"{"screenshots":[{"screenshot_id":"\#(screenshotID)","ocr_text":"Revenue","caption":"A chart"}]}"#
                        )
                }
            )
            let result = try await ScreenshotAnalysisService(runtime: pi.service).analyze([
                .init(id: screenshotID, imageData: Data([1]), mimeType: "image/png", model: saved),
            ])

            #expect(result.first?.caption == "A chart")
            #expect(pi.argument(after: "--model") == "openai/gpt-6-luna")
        }

        @Test
        func everySignedOutProviderSurfacesItsName() async {
            let pi = TestPiRuntime.generating(
                models: [TestPiTransport.model(provider: "old.cloud.databricks.com", id: "system.ai.claude-haiku-5-5")],
                messageForModel: { _ in
                    TestPiTransport.assistantEnd("", stopReason: "error", errorMessage: "401 Unauthorized", provider: "old.cloud.databricks.com")
                }
            )
            await #expect(throws: PiRuntimeError.providerSignInRequired("old.cloud.databricks.com")) {
                _ = try await ScreenshotAnalysisService(runtime: pi.service).analyze([
                    .init(
                        id: .v7(), imageData: Data([1]), mimeType: "image/png",
                        model: "old.cloud.databricks.com/system.ai.claude-haiku-5-5"
                    ),
                ])
            }
        }

        @Test(arguments: [false, true], [1280, 2000, 3200])
        func analysisAndSummaryBoundImagesAfterCropping(cropped: Bool, width: Int) async throws {
            let context = try #require(CGContext(
                data: nil, width: width, height: width * 3 / 4, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            let image = try #require(context.makeImage())
            let data = try #require(ImageEncoder.encodeJPEG(image))
            let meetingID = UUID.v7()
            let screenshotID = UUID.v7()
            let crop = cropped ? ScreenshotCropRect(x: 0.25, y: 0, width: 0.5, height: 1) : nil
            let screenshot = MeetingScreenshotRecord(
                id: screenshotID, meetingId: meetingID, capturedAt: .now,
                imageData: data, mimeType: "image/jpeg", cropRect: crop
            )
            let provider = ScreenshotContentProvider()
            // Inline analysis inputs contain display bytes; stored inputs are resolved by the provider.
            let resolved = try await provider.resolved(screenshot)
            let resolvedData = try #require(resolved.imageData)
            let resolvedSize = try #require(ImageEncoder.pixelSize(of: resolvedData))
            let resolvedLongEdge = max(resolvedSize.width, resolvedSize.height)
            let analysis = try await ScreenshotAnalysisService.agentInputs(for: [
                ScreenshotAnalysisInput(id: screenshotID, imageData: resolved.imageData, mimeType: resolved.mimeType),
            ])
            let summary = try await SummaryService.makeAgentInputs(.init(
                promptContext: .init(meetingId: meetingID, recordedAt: .now, calendarEvent: nil, projectName: nil, projectDescription: nil),
                transcriptText: "Transcript", noteText: nil,
                screenshots: [screenshot], recordingSessions: []
            ))
            for inputs in [analysis, summary] {
                let images = inputs.compactMap { input -> String? in
                    if case let .imageDataURI(uri) = input { return uri }
                    return nil
                }
                #expect(images.count == 1)
                let uri = try #require(images.first)
                let payload = try #require(uri.split(separator: ",", maxSplits: 1).last)
                let encoded = try #require(Data(base64Encoded: String(payload)))
                let size = try #require(ImageEncoder.pixelSize(of: encoded))
                #expect(max(size.width, size.height) == min(resolvedLongEdge, 1568))
                if resolvedLongEdge <= 1568 {
                    #expect(encoded == resolvedData)
                }
                let expectedRatio = cropped ? 2.0 / 3 : 4.0 / 3
                #expect(abs(Double(size.width) / Double(size.height) - expectedRatio) < 0.002)
                #expect(uri.hasPrefix("data:\(try #require(ImageEncoder.mimeType(for: encoded)));base64,"))
            }
            #expect(screenshot.imageData == data)
            #expect(ImageEncoder.pixelSize(of: data)?.width == width)
        }

        @Test
        func cancelledImagePreparationStopsBeforeEncoding() async {
            let preparation = Task {
                while !Task.isCancelled {
                    await Task.yield()
                }
                return try await ScreenshotAnalysisService.agentInputs(for: [
                    ScreenshotAnalysisInput(
                        id: .v7(),
                        imageData: Data([1]),
                        mimeType: "image/png"
                    ),
                ])
            }
            preparation.cancel()

            await #expect(throws: CancellationError.self) {
                _ = try await preparation.value
            }
        }

        @Test(arguments: [
            (nil as String?, "openai/gpt-6-luna"),
            ("openai/gpt-5.6-luna", "openai/gpt-5.6-luna"),
        ])
        func sendsOneStructuredLunaRequestForOneScreenshot(
            configuredModel: String?,
            expectedModel: String
        ) async throws {
            let screenshotID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
            let response = """
            {"screenshots":[
              {"screenshot_id":"\(screenshotID)","ocr_text":"Visible text","caption":"Visible caption"}
            ]}
            """
            let models = [expectedModel, "\(expectedModel.split(separator: "/")[0])/other-model"].map { reference in
                let parts = reference.split(separator: "/", maxSplits: 1).map(String.init)
                return TestPiTransport.model(provider: parts[0], id: parts[1])
            }
            let log = TestPiTransportLog()
            let pi = TestPiRuntime.generating(models: models.reversed(), reply: response, log: log)
            let analyzer = ScreenshotAnalysisService(runtime: pi.service)
            let input = ScreenshotAnalysisInput(
                id: screenshotID,
                imageData: Data([1]),
                mimeType: "image/png", outputLanguage: .en, model: configuredModel
            )

            let results = try await analyzer.analyze([input])

            #expect(results.map(\.screenshotID) == [screenshotID])
            #expect(results.map(\.ocrText) == ["Visible text"])
            #expect(results.map(\.caption) == ["Visible caption"])
            _ = try await analyzer.analyze([input])
            #expect(pi.launches.all.count(where: { $0.mode == .control }) == 1)
            #expect(pi.argument(after: "--model") == expectedModel)
            #expect(pi.argument(after: "--thinking") == "low")
            let instructions = try #require(pi.argument(after: "--system-prompt"))
            #expect(instructions.contains("in English."))
            #expect(instructions.contains("in its original language"))
            #expect(!instructions.contains("Expected text languages"))
            #expect(instructions.contains(#""required":["screenshots"]"#))
            let prompt = await log.all.last?.command("prompt")
            #expect(prompt?["images"]?.arrayValue?.count == 1)
        }

        @Test
        func dropsControlCharactersAndTerminalEscapesFromDegenerateOutput() async throws {
            let screenshotID = UUID.v7()
            let response = #"""
            {"screenshots":[{"screenshot_id":"\#(screenshotID)",
              "ocr_text":"Maps\n\u0007\n\u001b[0m\n\u001b[0m\n","caption":"A \u0013browser\nwindow"}]}
            """#
            let pi = TestPiRuntime.generating(models: [TestPiTransport.model(provider: "openai", id: "gpt-6-luna")], reply: response)

            let results = try await ScreenshotAnalysisService(runtime: pi.service).analyze([
                ScreenshotAnalysisInput(id: screenshotID, imageData: Data([1]), mimeType: "image/png"),
            ])

            #expect(results == [ScreenshotAnalysis(screenshotID: screenshotID, ocrText: "Maps", caption: "A browser window")])
        }

        @Test
        func rejectsMultipleScreenshots() async {
            let analyzer = ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)

            await #expect(throws: ScreenshotAnalysisError.invalidBatchSize) {
                _ = try await analyzer.analyze([
                    ScreenshotAnalysisInput(
                        id: .v7(),
                        imageData: Data([1]),
                        mimeType: "image/png"
                    ),
                    ScreenshotAnalysisInput(
                        id: .v7(),
                        imageData: Data([2]),
                        mimeType: "image/png"
                    ),
                ])
            }
        }

        @Test
        func rejectsCaptionThatBecomesEmptyAfterNormalization() async throws {
            let screenshotID = UUID.v7()
            let response = """
            {"screenshots":[
              {"screenshot_id":"\(screenshotID)","ocr_text":"Visible text","caption":"   "}
            ]}
            """
            let pi = TestPiRuntime.generating(models: [TestPiTransport.model(provider: "openai", id: "gpt-6-luna")], reply: response)
            let analyzer = ScreenshotAnalysisService(runtime: pi.service)

            await #expect(throws: ScreenshotAnalysisError.invalidResponse) {
                _ = try await analyzer.analyze([
                    ScreenshotAnalysisInput(
                        id: screenshotID,
                        imageData: Data([1]),
                        mimeType: "image/png"
                    ),
                ])
            }
        }
    }
#endif
