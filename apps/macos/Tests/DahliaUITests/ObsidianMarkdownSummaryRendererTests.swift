import DahliaStorage
import Foundation
@testable import DahliaAI
@testable import DahliaDomain
@testable import DahliaFoundation
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct ObsidianMarkdownSummaryRendererTests {
        /// MCP ヘルパーはアプリの `.lproj` を読めないため共有ターゲットの既定値を使う。
        /// 訳文が変わったら両経路の出力が食い違うので、ここで固定する。
        @Test
        func sharedActionItemsHeadingMatchesTheApplicationLocalization() {
            #expect(ObsidianMarkdownSummaryRenderer.defaultActionItemsHeading == L10n.actionItems)
        }

        @Test
        func rendersFrontmatterFilenameTranscriptLinksAndImages() throws {
            let meetingId = try #require(UUID(uuidString: "019E61FD-B5D6-7A04-AC25-4B820FE951E6"))
            let screenshotId = try #require(UUID(uuidString: "019E61FD-B5D6-7A04-AC25-4B820FE951E7"))
            let createdAt = Date(timeIntervalSince1970: 1_783_598_400)
            let screenshot = try storedScreenshot(id: screenshotId, meetingId: meetingId, capturedAt: createdAt)
            let document = SummaryDocument(
                title: "Weekly Sync/Review",
                sections: [
                    SummarySection(
                        id: UUID.v7(),
                        heading: "Summary",
                        blocks: [
                            .paragraph(
                                SummaryText("Decision", transcriptRef: TranscriptReference(time: "00:10:00"))
                            ),
                            .image(
                                screenshotId: screenshotId,
                                caption: SummaryText("Screen", transcriptRef: TranscriptReference(time: "00:11:00"))
                            ),
                        ]
                    ),
                ],
                tags: ["team"],
                actionItems: [
                    SummaryActionItem(title: "Send **notes**", assignee: "Aki"),
                ]
            )
            let context = SummaryRenderContext(meetingId: meetingId, createdAt: createdAt, screenshots: [screenshot])

            let rendered = ObsidianMarkdownSummaryRenderer.render(document: document, context: context)

            #expect(rendered.fileName == "2026-07-09-Weekly-SyncReview.md")
            #expect(rendered.markdown.contains("meeting_id: \"\(meetingId.uuidString)\""))
            #expect(rendered.markdown.contains("title: \"Weekly Sync/Review\""))
            #expect(rendered.markdown.contains("tags:\n  - team"))
            #expect(rendered.body.contains("[[\(meetingId.uuidString)#00:10:00|00:10:00]]"))
            let imageURL = ScreenshotFileStore.defaultDirectory
                .appending(path: "local/files/\(screenshotId.uuidString.lowercased())/original")
            #expect(rendered.body.contains("![](<\(imageURL.absoluteString)>)\n\nScreen"))
            #expect(rendered.body.contains("[[\(meetingId.uuidString)#00:11:00|00:11:00]]"))
            #expect(rendered.body.contains("## Action Items\n- [ ] Send **notes** (Aki)"))
            #expect(!rendered.body.contains("SQL(elements:"))
        }

        @Test
        func rendersCodeAndTableReferencesWithoutBreakingBlockMarkdown() throws {
            let meetingId = try #require(UUID(uuidString: "019E61FD-B5D6-7A04-AC25-4B820FE951E6"))
            let createdAt = Date(timeIntervalSince1970: 1_783_598_400)
            let document = SummaryDocument(
                title: "Refs",
                sections: [
                    SummarySection(
                        id: UUID.v7(),
                        heading: "Summary",
                        blocks: [
                            .code(
                                language: "swift",
                                content: SummaryText("func f() {\n    return 1\n}", transcriptRef: TranscriptReference(time: "00:10:00"))
                            ),
                            .table(
                                headers: [SummaryText("Topic")],
                                rows: [[SummaryText("Launch", transcriptRef: TranscriptReference(time: "00:11:00"))]]
                            ),
                        ]
                    ),
                ]
            )
            let context = SummaryRenderContext(meetingId: meetingId, createdAt: createdAt)

            let rendered = ObsidianMarkdownSummaryRenderer.render(document: document, context: context)

            #expect(rendered.body.contains("```swift\nfunc f() {\n    return 1\n}\n```\n\n([[\(meetingId.uuidString)#00:10:00|00:10:00]])"))
            #expect(!rendered.body.contains("``` ([["))
            #expect(rendered.body.contains("| Launch ([[\(meetingId.uuidString)#00:11:00|00:11:00]]) |"))
        }

        @Test
        func rendersListItemReferencesOnEachItem() throws {
            let meetingId = try #require(UUID(uuidString: "019E61FD-B5D6-7A04-AC25-4B820FE951E6"))
            let createdAt = Date(timeIntervalSince1970: 1_783_598_400)
            let document = SummaryDocument(
                title: "List refs",
                sections: [
                    SummarySection(
                        id: UUID.v7(),
                        heading: "Summary",
                        blocks: [
                            .bulletedList(items: [
                                SummaryText("Decision", transcriptRef: TranscriptReference(time: "00:10:00")),
                                SummaryText("Follow up", transcriptRef: TranscriptReference(time: "00:11:00")),
                            ]),
                        ]
                    ),
                ]
            )
            let context = SummaryRenderContext(meetingId: meetingId, createdAt: createdAt)

            let rendered = ObsidianMarkdownSummaryRenderer.render(document: document, context: context)

            #expect(rendered.body.contains("- Decision ([[\(meetingId.uuidString)#00:10:00|00:10:00]])"))
            #expect(rendered.body.contains("- Follow up ([[\(meetingId.uuidString)#00:11:00|00:11:00]])"))
        }

        @Test
        func legacyMarkdownParseRenderNormalizesScreenshotFilename() throws {
            let meetingId = UUID.v7()
            let screenshotId = try #require(UUID(uuidString: "019E61FD-B5D6-7A04-AC25-4B820FE951E6"))
            let createdAt = Date(timeIntervalSince1970: 1_783_598_400)
            let screenshot = try storedScreenshot(id: screenshotId, meetingId: meetingId, capturedAt: createdAt)
            let context = SummaryRenderContext(meetingId: meetingId, createdAt: createdAt, screenshots: [screenshot])
            let document = LegacyMarkdownSummaryParser.parse(
                markdown: "## Summary\n\nSee ![[_dahlia/screenshots/\(screenshotId.uuidString).webp|Screen]]",
                title: "Legacy",
                context: context
            )

            let rendered = ObsidianMarkdownSummaryRenderer.render(document: document, context: context)

            #expect(rendered.body.contains("![](<file://"))
            #expect(rendered.body.contains("Screen"))
            #expect(!rendered.body.contains("_dahlia/screenshots"))
        }

        @Test
        func rendersCaptionWithoutEmbedWhenOriginalIsNotStored() {
            let screenshotId = UUID.v7()
            let document = SummaryDocument(
                title: "Pending",
                sections: [
                    SummarySection(
                        id: UUID.v7(),
                        heading: "Summary",
                        blocks: [.image(screenshotId: screenshotId, caption: SummaryText("Screen"))]
                    ),
                ]
            )
            let context = SummaryRenderContext(meetingId: UUID.v7(), createdAt: .now)

            let rendered = ObsidianMarkdownSummaryRenderer.render(document: document, context: context)

            #expect(rendered.body == "## Summary\n\nScreen")
        }

        @Test
        func rendersCroppedVariantURLWhenCropRectIsPresentAndOriginalWhenAbsent() throws {
            let meetingId = UUID.v7()
            let croppedId = UUID.v7()
            let originalId = UUID.v7()
            let createdAt = Date(timeIntervalSince1970: 1_783_598_400)
            let cropRect = try #require(ScreenshotCropRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8))
            var croppedShot = try storedScreenshot(id: croppedId, meetingId: meetingId, capturedAt: createdAt)
            croppedShot.cropRect = cropRect
            let originalShot = try storedScreenshot(id: originalId, meetingId: meetingId, capturedAt: createdAt)
            let document = SummaryDocument(
                title: "Slides",
                sections: [
                    SummarySection(
                        id: UUID.v7(),
                        heading: "Summary",
                        blocks: [
                            .image(screenshotId: croppedId, caption: SummaryText("Cropped")),
                            .image(screenshotId: originalId, caption: SummaryText("Original")),
                        ]
                    ),
                ]
            )
            let context = SummaryRenderContext(meetingId: meetingId, createdAt: createdAt, screenshots: [croppedShot, originalShot])

            let rendered = ObsidianMarkdownSummaryRenderer.render(document: document, context: context)

            let reference = try #require(croppedShot.localReference)
            let source = try JSONDecoder().decode(ScreenshotRemoteReference.self, from: Data(reference.utf8))
            #expect(rendered.body.contains(source.displayCacheKey(cropRect: cropRect)))
            #expect(rendered.body.contains("\(originalId.uuidString.lowercased())/original"))
        }

        private func storedScreenshot(id: UUID, meetingId: UUID, capturedAt: Date) throws -> MeetingScreenshotRecord {
            try MeetingScreenshotRecord(
                id: id,
                meetingId: meetingId,
                capturedAt: capturedAt,
                mimeType: "image/webp",
                localReference: ScreenshotRemoteReference(
                    origin: "",
                    accountConnectionId: nil,
                    fileId: id,
                    contentHash: String(repeating: "0", count: 64)
                ).jsonString()
            )
        }
    }
#endif
