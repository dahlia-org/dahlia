#if canImport(Testing)
    import DahliaUI
    import Foundation
    import Testing

    struct WebSurfaceMessageTests {
        @Test
        func parsesTheSharedProtocolWithoutDiscardingDocumentRecovery() {
            #expect(WebSurfaceMessage(["type": "presented", "seq": 4]) == .presented(4))
            #expect(WebSurfaceMessage(["type": "requestPage", "direction": "earlier"]) == .requestPage(earlier: true))
            #expect(WebSurfaceMessage(["type": "update", "update": "AAA=", "recovery": "full copy"]) == .update("AAA=", recovery: "full copy"))
            #expect(WebSurfaceMessage(["type": "focus", "focused": "false"]) == .focus(false))
            #expect(WebSurfaceMessage(["type": "page", "index": 0, "count": 0]) == .page(index: 0, count: 0))
        }

        @Test
        func rejectsMalformedActionsUnsafeLinksAndNonfiniteGeometry() {
            let malformed: [[String: Any]] = [
                ["type": "presented"], ["type": "requestPage", "direction": "unknown"],
                ["type": "decide", "thread": "thread", "request": "request"],
                ["type": "height", "height": "nan"], ["type": "focus", "focused": "maybe"],
                ["type": "viewport", "seq": 1, "following": true, "offset": Double.infinity],
                ["type": "showMeeting", "id": UUID().uuidString, "rect": ["x": Double.nan]],
                ["type": "link", "url": "file:///private/tmp/secret"],
                ["type": "link", "url": "javascript:alert(1)"], ["type": "unknown"],
            ]
            for body in malformed {
                #expect(WebSurfaceMessage(body) == nil)
            }
        }
    }
#endif
