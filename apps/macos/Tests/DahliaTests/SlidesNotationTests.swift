import Foundation
@testable import DahliaRuntimeSupport

#if canImport(Testing)
    import Testing

    struct SlidesNotationTests {
        private struct Fixture: Decodable {
            let name: String
            let sample: Bool
            let accept: Bool
            let stop: String?
            let page: JSONValue
        }

        private struct Fixtures: Decodable {
            let deskTools: String
            let fixtures: [Fixture]
        }

        private static func fixtures() throws -> [Fixture] {
            let url = try #require(Bundle.module.url(forResource: "fixtures", withExtension: "json", subdirectory: "Fixtures/SlidesConformance"))
            return try JSONDecoder().decode(Fixtures.self, from: Data(contentsOf: url)).fixtures
        }

        private static func page(_ json: String) throws -> JSONValue {
            try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        }

        private static func message(_ page: JSONValue) -> String? {
            do {
                try SlidesNotation.validatePage(page, at: "page")
                return nil
            } catch {
                return "\(error)"
            }
        }

        @Test
        func everyFixtureMatchesTheDeskToolsVerdict() throws {
            let fixtures = try Self.fixtures()
            #expect(fixtures.count(where: \.sample) >= 20)
            #expect(fixtures.contains { !$0.accept })
            for fixture in fixtures {
                let message = Self.message(fixture.page)
                #expect(
                    (message == nil) == fixture.accept,
                    "\(fixture.name): desk-tools \(fixture.stop ?? "accepts"), Dahlia \(message ?? "accepts")"
                )
                if fixture.sample { #expect(message == nil, "\(fixture.name) must be accepted") }
            }
        }

        @Test
        func bundledSchemaUsesOnlyImplementedKeywords() throws {
            let url = try #require(Bundle.runtimeSupport.url(forResource: "SlidesSchema", withExtension: "json"))
            let schema = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
            var unknown: Set<String> = []
            func scan(_ value: JSONValue, namingMap: Bool) {
                switch value {
                case let .object(object):
                    for (key, child) in object {
                        if !namingMap, !SlidesSchemaValidator.validationKeywords.contains(key),
                           !SlidesSchemaValidator.annotationKeywords.contains(key) {
                            unknown.insert(key)
                        }
                        // Keys of properties and $defs are names, not keywords; their values are schemas again.
                        scan(child, namingMap: !namingMap && (key == "properties" || key == "$defs"))
                    }
                case let .array(items):
                    items.forEach { scan($0, namingMap: false) }
                default:
                    break
                }
            }
            scan(schema, namingMap: false)
            #expect(unknown.isEmpty, "Schema keywords the validator does not implement: \(unknown.sorted())")
        }

        @Test
        func rejectsFileHeadersRawAndUnknownKeysWithTheirLocation() throws {
            let raw = try Self.page(#"{"type": "slide", "body": [{"type": "card", "text": "a", "raw": {"zebra": false}}]}"#)
            #expect(Self.message(raw) == #"page.body[0] (card): unknown key "raw""#)
            let header = try Self.page(#"{"apiVersion": "slides/v1", "kind": "page", "title": "a"}"#)
            #expect(Self.message(header)?.contains("apiVersion") == true)
            let unknown = try Self.page(#"{"type": "slide", "body": [{"type": "stat", "value": "1", "tone": "accent"}]}"#)
            #expect(Self.message(unknown)?.hasPrefix(#"page.body[0] (stat): unknown key "tone""#) == true)
            let type = try Self.page(#"{"type": "slide", "body": [{"type": "card", "text": 3}]}"#)
            #expect(Self.message(type) == "page.body[0].text: must be string")
            let typeName = try Self.page(#"{"type": "slide", "body": [{"type": "html", "html": "<b>"}]}"#)
            #expect(Self.message(typeName)?.contains("type must be one of") == true)
        }

        @Test
        func acceptsDahliaImageReferencesAndListsThem() throws {
            let page = try Self.page(#"""
            {"title": "a", "body": [
              {"type": "image", "src": "file_01jq3z2x4v8k9m0n1p2r3s4t5v"},
              {"type": "row", "items": [{"type": "card", "head": "b", "image": "file_01jq3z2x4v8k9m0n1p2r3s4t5w", "text": "[next](#page_01jq3z2x4v8k9m0n1p2r3s4t5x)"}]},
              {"type": "list", "items": [{"text": "c", "image": "https://example.com/c.png"}, "d"]}
            ]}
            """#)
            try SlidesNotation.validatePage(page, at: "page")
            #expect(SlidesNotation.imageSources(in: page).map(\.path) == ["body[0].src", "body[1].items[0].image", "body[2].items[0].image"])
            #expect(SlidesNotation.imageSources(in: page).map(\.value).first == "file_01jq3z2x4v8k9m0n1p2r3s4t5v")
            #expect(SlidesNotation.pageLinks(in: page) == ["page_01jq3z2x4v8k9m0n1p2r3s4t5x"])
        }

        @Test
        func validatesTheDeckHeader() throws {
            try SlidesNotation.validateHeader(Self.page(#"{"theme": "navy", "authorNotes": ["a"]}"#), at: "header")
            try SlidesNotation.validateHeader(Self.page("{}"), at: "header")
            #expect(throws: SlidesNotationError.self) { try SlidesNotation.validateHeader(Self.page(#"{"name": "a"}"#), at: "header") }
            #expect(throws: SlidesNotationError.self) { try SlidesNotation.validateHeader(Self.page(#"{"authorNotes": [1]}"#), at: "header") }
        }
    }
#endif
