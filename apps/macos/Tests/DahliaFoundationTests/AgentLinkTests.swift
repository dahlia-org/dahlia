import Foundation
@testable import DahliaFoundation
#if canImport(Testing)
    import Testing

    struct AgentLinkTests {
        @Test(arguments: [nil, "work/Accounts/顧客 A/dashboard.html", "work/Accounts/evidence/meeting.md", "views/report.markdown"])
        func canonicalLinksRoundTrip(path: String?) throws {
            let link = try #require(AgentLink(directory: "account-analyst", filePath: path))
            #expect(AgentLink(link.url) == link)
            #expect(link.url.absoluteString.hasPrefix("dahlia://agents/account-analyst/"))
        }

        @Test(arguments: ["work/Accounts/dashboard.html", "views/report.html", "views/project"])
        func portableViewsRoundTripHomeRelativePathsAndTranslations(path: String) throws {
            var fields: [String: Any] = ["name": ["en": "Report", "ja": "レポート"], "path": path]
            let command = path == "views/project" ? "npm run dev" : nil
            fields["command"] = command
            let view = try JSONDecoder().decode(AgentDefinition.View.self, from: JSONSerialization.data(withJSONObject: fields))
            #expect(view.path == path)
            #expect(view.command == command)
            #expect(view.name.ja == "レポート")
            let encoded = try String(decoding: JSONEncoder().encode(view), as: UTF8.self)
            #expect(!encoded.contains("kind"))
            #expect(try JSONDecoder().decode(AgentDefinition.View.self, from: Data(encoded.utf8)) == view)
        }

        @Test(arguments: ["100%-coverage", "%2e%2e", "%FF", "team\\agent"])
        func literalPercentNamesAreEncodedAndDecodedExactlyOnce(directory: String) throws {
            let link = try #require(AgentLink(directory: directory, filePath: "work/100%-coverage.html"))
            #expect(link.url.absoluteString.contains("%25"))
            #expect(AgentLink(link.url) == link)
            let literal = try #require(AgentLink(directory: directory, filePath: "work/%2e%2e/evidence.md"))
            #expect(AgentLink(literal.url)?.filePath == "work/%2e%2e/evidence.md")
        }

        @Test func onlySameAgentAndRootLinksStayInTheCurrentPreview() throws {
            let source = try #require(AgentLink(directory: "analyst", filePath: "work/Accounts/dashboard.html"))
            #expect(AgentLink(directory: "analyst", filePath: "work/Accounts/evidence/meeting.md")?.path(inSameRootAs: source)
                == "work/Accounts/evidence/meeting.md")
            #expect(AgentLink(directory: "other", filePath: "work/Accounts/evidence/meeting.md")?.path(inSameRootAs: source) == nil)
            #expect(AgentLink(directory: "analyst", filePath: "views/index.html")?.path(inSameRootAs: source) == nil)
            #expect(AgentLink(directory: "analyst")?.path(inSameRootAs: source) == nil)
        }

        @Test(arguments: [
            "dahlia://agents/a/view/work/../secret.md", "dahlia://agents/a/view/work/%2e%2e/secret.md",
            "dahlia://agents/a/view/work/a%2fb.md", "dahlia://agents/a/view/work/a%5cb.md",
            "dahlia://agents/a/view/work//x.md", "dahlia://agents/a/view/work/.secret.md",
            "dahlia://agents/a/view/work/x.js", "dahlia://agents/a/view/secret.md", "dahlia://agents/a/view/skills/x.md",
            "dahlia://agents/a/chat/extra", "dahlia://user@agents/a/chat", "dahlia://agents:9/a/chat",
            "dahlia://agents/a/chat?run=1", "dahlia-view://local/Accounts/dashboard.html",
            "dahlia://agents/%FF/a/chat", "dahlia://agents/a/%FF/chat",
            "dahlia://agents/a/view/work/%FF/report.md", "dahlia://agents/a/view/work/report%FF.md",
            "dahlia://agents/a/view/work/%C0%AF/report.md", "dahlia://agents/a/view/work/%ED%A0%80/report.md",
        ])
        func rejectsMalformedOrUnscopedLinks(value: String) throws {
            #expect(try AgentLink(#require(URL(string: value))) == nil)
        }
    }
#endif
