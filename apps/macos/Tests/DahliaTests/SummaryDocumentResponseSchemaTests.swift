import DahliaStorage
import Foundation
@testable import Dahlia
@testable import DahliaAI
@testable import DahliaFoundation
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct SummaryDocumentResponseSchemaTests {
        @Test
        func requiresTextContainersWithoutExtraFields() throws {
            let schemaObject = try JSONSerialization.jsonObject(with: SummaryDocumentResponse.outputSchema)
            let schema = try #require(schemaObject as? [String: Any])
            let required = try #require(schema["required"] as? [String])
            let properties = try #require(schema["properties"] as? [String: Any])
            let title = try #require(properties["title"] as? [String: Any])
            let description = try #require(properties["description"] as? [String: Any])
            let sections = try #require(properties["sections"] as? [String: Any])
            let tags = try #require(properties["tags"] as? [String: Any])
            let tagItems = try #require(tags["items"] as? [String: Any])
            let sectionItems = try #require(sections["items"] as? [String: Any])
            let sectionProperties = try #require(sectionItems["properties"] as? [String: Any])
            let blocks = try #require(sectionProperties["blocks"] as? [String: Any])
            let blockItems = try #require(blocks["items"] as? [String: Any])
            let blockProperties = try #require(blockItems["properties"] as? [String: Any])
            let blockRequired = try #require(blockItems["required"] as? [String])
            let content = try #require(blockProperties["content"] as? [String: Any])
            let contentRequired = try #require(content["required"] as? [String])
            let blockList = try #require(blockProperties["items"] as? [String: Any])
            let blockListItem = try #require(blockList["items"] as? [String: Any])
            let blockListItemRequired = try #require(blockListItem["required"] as? [String])
            let actionItems = try #require(properties["action_items"] as? [String: Any])
            let items = try #require(actionItems["items"] as? [String: Any])

            #expect(required.contains("sections"))
            #expect(sections["minItems"] as? Int == 1)
            #expect(blocks["minItems"] as? Int == 1)
            #expect(title["minLength"] as? Int == 1)
            #expect(title["maxLength"] as? Int == 120)
            #expect(required.contains("description"))
            #expect(description["minLength"] as? Int == 1)
            #expect(description["maxLength"] as? Int == 240)
            #expect(tagItems["pattern"] as? String == "^[a-z0-9_]*[a-z][a-z0-9_]*$")
            #expect(required.contains("action_items"))
            #expect(blockRequired == ["type", "level", "content", "items", "language", "image_id"])
            #expect(contentRequired == ["text", "transcript_ref"])
            #expect(blockListItemRequired == ["text", "transcript_ref", "checked"])
            #expect((blockItems["additionalProperties"] as? Bool) == false)
            #expect((content["additionalProperties"] as? Bool) == false)
            #expect((blockListItem["additionalProperties"] as? Bool) == false)
            #expect((items["additionalProperties"] as? Bool) == false)
            #expect((sections["description"] as? String)?.contains("Do not include an Action Items section") == true)
            #expect((actionItems["description"] as? String)?.contains("only location") == true)
        }

        @Test
        func decodesLegacyStructuredResponseWithoutDescription() {
            let response = """
            {"title":"Legacy","sections":[],"tags":[],"action_items":[]}
            """
            let context = SummaryRenderContext(meetingId: .v7(), createdAt: .now, screenshots: [])

            let document = SummaryService.decodeSummaryDocument(from: response, context: context)

            #expect(document.title == "Legacy")
            #expect(document.description.isEmpty)
        }

        @Test
        func blocksWithoutTheirInapplicableFieldsStillDecode() throws {
            // Models that see the schema only in the prompt (Databricks GLM and Kimi) may leave out fields a block does not use.
            let response = """
            {"title":"T","description":"D","sections":[{"heading":"H","blocks":[
              {"type":"paragraph","content":{"text":"Body","transcript_ref":null}},
              {"type":"bulleted_list","items":[{"text":"One","transcript_ref":null}]}
            ]},{"heading":"Empty"}],"action_items":[{"title":"Send deck"}]}
            """

            let decoded = try JSONDecoder().decode(SummaryDocumentResponse.self, from: Data(response.utf8))

            let blocks = try #require(decoded.sections.first?.blocks)
            #expect(blocks.map(\.type) == ["paragraph", "bulleted_list"])
            #expect(blocks[0].content.text == "Body" && blocks[0].items.isEmpty && blocks[0].imageId.isEmpty)
            #expect(blocks[1].content.text.isEmpty && blocks[1].items.map(\.checked) == [false])
            #expect(decoded.sections.last?.blocks.isEmpty == true)
            #expect(decoded.tags.isEmpty && decoded.actionItems == [SummaryActionItem(title: "Send deck", assignee: "")])
            // A block without the field its type carries text in still fails, instead of saving an empty summary.
            for block in [#"{}"#, #"{"type":"paragraph","text":"Body"}"#, #"{"type":"checklist"}"#] {
                #expect(throws: DecodingError.self) {
                    try JSONDecoder().decode(
                        SummaryDocumentResponse.self,
                        from: Data(#"{"title":"T","sections":[{"heading":"H","blocks":[\#(block)]}]}"#.utf8)
                    )
                }
            }
        }

        @Test
        func actionItemsWithAPlaceholderBodyDoNotCountAsASummary() {
            let context = SummaryRenderContext(meetingId: .v7(), createdAt: .now)
            for text in ["_", "---", "…", "** **"] {
                let reply = #"{"title":"Weekly sync","sections":[{"heading":"Summary","blocks":[{"type":"paragraph","content":{"text":"\#(text)","transcript_ref":"00:04:05"}}]}],"action_items":[{"title":"Send notes","assignee":"Team"}]}"#
                #expect(throws: PiRuntimeError.emptyResponse) {
                    try SummaryService.generatedDocument(from: reply, context: context)
                }
            }
        }

        @Test
        func headingsAndTranscriptReferencesDoNotSubstituteForBodyText() {
            let context = SummaryRenderContext(meetingId: .v7(), createdAt: .now)
            for block in [
                #"{"type":"heading","content":{"text":"Decisions"}}"#,
                #"{"type":"unsupported","content":{"text":"A chart"}}"#,
                #"{"type":"paragraph","content":{"text":"[[meeting#00:04:05|00:04:05]]"}}"#,
                #"{"type":"bulleted_list","items":[{"text":"_","transcript_ref":"00:04:05"}]}"#,
            ] {
                #expect(throws: PiRuntimeError.emptyResponse) {
                    try SummaryService.generatedDocument(
                        from: #"{"title":"T","sections":[{"heading":"Summary","blocks":[\#(block)]}]}"#,
                        context: context
                    )
                }
            }
        }

        @Test
        func shortMultilingualBodyAndListsRemainValid() throws {
            let context = SummaryRenderContext(meetingId: .v7(), createdAt: .now)
            for block in [
                #"{"type":"paragraph","content":{"text":"承認済み"}}"#,
                #"{"type":"bulleted_list","items":[{"text":"Ship it"}]}"#,
                #"{"type":"numbered_list","items":[{"text":"123"}]}"#,
                #"{"type":"checklist","items":[{"text":"مرحبا"}]}"#,
                #"{"type":"paragraph","content":{"text":"Shipped [release notes](https://example.com/notes)."}}"#,
                #"{"type":"paragraph","content":{"text":"Approved [[meeting-note|Decision]]."}}"#,
                #"{"type":"paragraph","content":{"text":"Shipped ![chart](https://example.com/chart.png)."}}"#,
                #"{"type":"code","language":"markdown","content":{"text":"[label](https://example.com)"}}"#,
            ] {
                let document = try SummaryService.generatedDocument(
                    from: #"{"title":"T","sections":[{"heading":"","blocks":[\#(block)]}]}"#,
                    context: context
                )
                #expect(document.sections.first?.blocks.count == 1)
            }
        }

        @Test(arguments: ["paragraph", "quote", "bulleted_list", "numbered_list", "checklist"], [
            "[00:04:05](https://example.com/recording)",
            "<https://example.com/recording>",
            "https://example.com/recording",
            "![Slide](https://example.com/slide.png)",
            "[00:04:05][recording]\n\n[recording]: https://example.com/video",
            "![[missing-slide.png|A chart]]",
            "[[meeting-note|Recording]]",
            "# Heading",
        ])
        func markdownReferencesAndImagesAloneAreNotBodyText(type: String, text: String) throws {
            let encoded = try String(decoding: JSONEncoder().encode(text), as: UTF8.self)
            let block = ["bulleted_list", "numbered_list", "checklist"].contains(type)
                ? #"{"type":"\#(type)","items":[{"text":\#(encoded)}]}"#
                : #"{"type":"\#(type)","content":{"text":\#(encoded)}}"#
            #expect(throws: PiRuntimeError.emptyResponse) {
                try SummaryService.generatedDocument(
                    from: #"{"title":"T","sections":[{"heading":"Summary","blocks":[\#(block)]}]}"#,
                    context: .init(meetingId: .v7(), createdAt: .now)
                )
            }
        }

        @Test(arguments: ["known", "unknown", "invalid"])
        func imageOnlyRepliesFailWithoutChangingLegacyCaptionDecoding(kind: String) throws {
            let screenshot = MeetingScreenshotRecord(id: .v7(), meetingId: .v7(), capturedAt: .now, imageData: Data(), mimeType: "image/png")
            let context = SummaryRenderContext(meetingId: screenshot.meetingId, createdAt: .now, screenshots: [screenshot])
            let imageID = switch kind {
            case "known": screenshot.id.uuidString
            case "unknown": UUID.v7().uuidString
            default: "unknown"
            }
            let response = #"{"title":"T","sections":[{"heading":"","blocks":[{"type":"image","image_id":"\#(imageID)","content":{"text":"A chart"}}]}]}"#
            #expect(throws: PiRuntimeError.emptyResponse) { try SummaryService.generatedDocument(from: response, context: context) }
            if kind != "known" {
                let legacy = SummaryService.decodeSummaryDocument(from: response, context: context)
                #expect(legacy.sections.first?.blocks == [.paragraph("A chart")])
            }
        }

        @Test
        func aReplyWithoutTitleOrContentFailsInsteadOfReplacingTheSummary() throws {
            let context = SummaryRenderContext(meetingId: .v7(), createdAt: .now, screenshots: [])
            for reply in [
                #"{"title":"","sections":[]}"#,
                #"{"title":"T","sections":[]}"#,
                #"{"title":"T","description":"Tasks to follow up","sections":[],"action_items":[{"title":"Send notes"}]}"#,
                #"{"title":"T","sections":[{"heading":"Summary","blocks":[{"type":"bulleted_list","items":[]}]}],"action_items":[{"title":"Send notes"}]}"#,
                #"{"title":"","sections":[{"heading":"H","blocks":[{"type":"paragraph","content":{"text":"Body"}}]}]}"#,
                #"{"title":"T","sections":[{"heading":"H","blocks":[{"type":"paragraph","content":{"text":"  "}}]}]}"#,
            ] {
                #expect(throws: PiRuntimeError.emptyResponse) {
                    try SummaryService.generatedDocument(from: reply, context: context)
                }
            }
            let document = try SummaryService.generatedDocument(
                from: #"{"title":"T","sections":[{"heading":"H","blocks":[{"type":"paragraph","content":{"text":"Body"}}]}]}"#,
                context: context
            )
            #expect(document.title == "T" && document.sections.first?.blocks.isEmpty == false)
            // Claude and Gemini get the schema without its length limits, so Dahlia caps the title itself.
            let long = try SummaryService.generatedDocument(
                from: #"{"title":"\#(String(repeating: "あ", count: 130))","sections":[{"heading":"H","blocks":[{"type":"paragraph","content":{"text":"Body"}}]}]}"#,
                context: context
            )
            #expect(long.title == String(repeating: "あ", count: 120))
        }
    }
#endif
