import Foundation
@testable import DahliaFoundation

#if canImport(Testing)
    import Testing

    struct SlidesNotationTests {
        private static func page(_ json: String) throws -> JSONValue {
            try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        }

        private static func message(_ page: JSONValue, header: JSONValue = .object([:])) throws -> String? {
            let check = try SlidesBuildCheck()
            do {
                try SlidesNotation.validatePage(page, header: header, check: check, at: "page")
                return nil
            } catch {
                return "\(error)"
            }
        }

        @Test
        func kumuChecksPages() throws {
            let page = try Self.page(#"""
            {"kicker": "これから", "title": "流れを 1 本にする", "body": [{"type": "row", "arrows": true, "items": [
              {"type": "card", "num": 1, "title": "取り込む", "text": "届いたまま残す", "backgroundColor": "PANEL"},
              {"type": "card", "num": 2, "title": "整える", "text": "- 型をそろえる\n- 重複を外す"}]}]}
            """#)
            #expect(try Self.message(page) == nil)
            // Dahlia 2.0.3 saved theme color names and older keys; kumu names the new one.
            let color = try Self.page(#"{"title": "a", "body": [{"type": "card", "title": "b", "text": "c", "fill": "NAVY"}]}"#)
            #expect(try Self.message(color)?.hasPrefix("page.body[0]") == true)
            let key = try Self.page(#"{"title": "a", "body": [{"type": "card", "head": "b", "text": "c"}]}"#)
            #expect(try Self.message(key)?.contains("Did you mean title") == true)
            let unknown = try Self.page(#"{"title": "a", "body": [{"type": "html", "html": "<b>"}]}"#)
            #expect(try Self.message(unknown)?.hasPrefix("page.body[0]") == true)
        }

        @Test
        func linksToOtherPagesDoNotStopTheCheck() throws {
            let page = try Self.page(#"{"title": "a", "body": [{"type": "text", "text": "[next](#page_01jq3z2x4v8k9m0n1p2r3s4t5x)"}]}"#)
            #expect(try Self.message(page) == nil)
        }

        @Test
        func rejectsFileHeadersRawAndIDsWithTheirLocation() throws {
            let raw = try Self.page(#"{"type": "blank", "body": [{"type": "card", "text": "a", "raw": {"zebra": false}}]}"#)
            #expect(try Self.message(raw) == #"page.body[0]: unknown key "raw""#)
            let header = try Self.page(#"{"apiVersion": "slides/v1", "kind": "page", "title": "a"}"#)
            #expect(try Self.message(header)?.contains("apiVersion") == true)
        }

        @Test
        func codeJSONKeepsReservedKeysAsLiteralData() throws {
            let page = try Self
                .page(
                    #"{"title":"Example","body":[{"type":"code","json":{"apiVersion":"slides/v1","kind":"page","body":[{"raw":{"icon":"logos:aws"}}]}}]}"#
                )
            #expect(try Self.message(page) == nil)
        }

        @Test
        func assetImagesBuildAsPlaceholders() throws {
            let page = try Self.page(#"{"title":"Images","body":[{"type":"image","src":"asset:gcp/bigquery.png","h":2}]}"#)
            #expect(try Self.message(page) == nil)
        }

        @Test
        func flowLinksAreRemappedWithoutChangingNodeIDs() throws {
            let old = "page_00000000000000000000000001", new = "page_00000000000000000000000002"
            let page = try Self
                .page(
                    #"{"title":"Flow","body":[{"type":"flow","nodes":[{"id":"\#(old)","text":"[node](#\#(old))"}],"edges":[{"from":"\#(old)","to":"\#(old)","label":"[edge](#\#(old))"}]}]}"#
                )
            #expect(SlidesNotation.pageLinks(in: page) == [old, old])
            let remapped = SlidesNotation.remappingPageLinks(in: page) { _ in new }
            #expect(SlidesNotation.pageLinks(in: remapped) == [new, new])
            let flow = try #require(remapped.objectValue?["body"]?.arrayValue?.first?.objectValue)
            #expect(flow["nodes"]?.arrayValue?.first?.objectValue?["id"] == .string(old))
            #expect(flow["edges"]?.arrayValue?.first?.objectValue?["from"] == .string(old))
        }

        @Test
        func plainFieldsAreNotDiscoveredOrRemappedAsLinks() throws {
            let page = try Self.page(#"""
            {"title":"[title](#page_00000000000000000000000001)",
             "kicker":"[kicker](#page_00000000000000000000000001)",
             "lead":"[lead](#page_00000000000000000000000001)",
             "takeaway":{"text":"[text](#page_00000000000000000000000001)","subtitle":"[sub](#page_00000000000000000000000001)"},
             "body":[{"type":"card","title":"[card](#page_00000000000000000000000001)","text":"Details"},
                     {"type":"card","items":[{"title":"[item](#page_00000000000000000000000001)","text":"Details"}]},
                     {"type":"list","items":[{"title":"[item](#page_00000000000000000000000001)","text":"Details"}]}]}
            """#)
            #expect(SlidesNotation.pageLinks(in: page).isEmpty)
            #expect(SlidesNotation.remappingPageLinks(in: page) { _ in "page_00000000000000000000000002" } == page)
            #expect(try Self.message(page) == nil)
        }

        @Test
        func iconsMustBeBundledTablerIcons() throws {
            let tabler = try Self
                .page(
                    #"{"title": "a", "body": [{"type": "card", "icon": "tabler:database", "title": "b", "text": "c"}, {"type": "icon", "icon": "tabler:cloud"}]}"#
                )
            #expect(try Self.message(tabler) == nil)
            let other = try Self.page(#"{"title": "a", "body": [{"type": "list", "items": [{"icon": "logos:aws", "text": "b"}]}]}"#)
            #expect(try Self
                .message(other) == #"page.body[0].items[0].icon: "logos:aws" is not a bundled icon (Tabler icons only, such as tabler:database)"#)
            let missing = try Self.page(#"{"title": "a", "body": [{"type": "icon", "icon": "tabler:no-such-icon"}]}"#)
            #expect(try Self.message(missing)?.contains("not a bundled icon") == true)
            let code = try Self.page(#"{"title": "a", "body": [{"type": "code", "json": {"icon": "logos:aws"}}]}"#)
            #expect(try Self.message(code) == nil)
        }

        @Test
        func listsImagesAndPageLinks() throws {
            let page = try Self.page(#"""
            {"title": "a", "citation": "[back](#page_01jq3z2x4v8k9m0n1p2r3s4t5y)", "background": {"src": "https://example.com/bg.png"}, "body": [
              {"type": "image", "src": "https://example.com/a.png", "h": 2},
              {"type": "row", "items": [{"type": "card", "title": "b", "image": "asset:gcp/bigquery.png", "text": "[next](#page_01jq3z2x4v8k9m0n1p2r3s4t5x)"}]},
              {"type": "list", "items": [{"text": "c", "image": "https://example.com/c.png"}, "d"]}
            ]}
            """#)
            #expect(SlidesNotation.imageSources(in: page).map(\.path) == [
                "background.src",
                "body[0].src",
                "body[1].items[0].image",
                "body[2].items[0].image",
            ])
            #expect(SlidesNotation.pageLinks(in: page) == ["page_01jq3z2x4v8k9m0n1p2r3s4t5y", "page_01jq3z2x4v8k9m0n1p2r3s4t5x"])
        }

        @Test
        func validatesTheDeckHeaderWithKumu() throws {
            let check = try SlidesBuildCheck()
            func validate(_ json: String) throws {
                try SlidesNotation.validateHeader(Self.page(json), check: check, at: "header")
            }
            try validate(#"{"theme": "navy", "authorNotes": ["a"]}"#)
            try validate("{}")
            #expect(throws: SlidesNotationError.self) { try validate(#"{"name": "a"}"#) }
            #expect(throws: SlidesNotationError.self) { try validate(#"{"authorNotes": [1]}"#) }
            #expect(throws: SlidesNotationError.self) { try validate(#"{"theme": "no-such-theme"}"#) }
        }
    }
#endif
