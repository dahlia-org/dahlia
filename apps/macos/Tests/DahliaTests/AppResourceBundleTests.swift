#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import Testing
    @testable import Dahlia
    import DahliaAI

    struct AppResourceBundleTests {
        @Test
        func swiftPMRunnerResolvesTheAppOwnedResourcesAfterUIMoves() throws {
            let bundle = try #require(ResourceLocator.application.bundle)
            #expect(bundle.bundleURL.lastPathComponent == "Dahlia_Dahlia.bundle")
            for name in ["chat-surface", "transcript-surface", "document-editor", "canvas-surface"] {
                #expect(bundle.url(forResource: name, withExtension: "html") != nil)
            }
            #expect(Bundle.dahliaFoundation.url(forResource: "CanvasIcons", withExtension: "json") != nil)
            #expect(Bundle.dahliaFoundation.url(forResource: "canvas-check.global", withExtension: "js") != nil)
        }

        @Test
        func sharedPiResourcesAreSelfContained() throws {
            let resources = ResourceLocator.application
            let entry = try PiBundle.resourceURL("dahlia.ts", resources: resources)
            let root = entry.deletingLastPathComponent().deletingLastPathComponent().appending(path: "pi-shared")
            for name in [
                "databricks-models.json", "pi-hermes-skills/hermes/prompts.json", "pi-hermes-skills/hermes/threat-patterns.json",
                "pi-auto-review/index.ts", "pi-auto-review/LICENSE",
            ] {
                #expect(try PiBundle.resourceURL(name, resources: resources) == root.appending(path: name))
            }
            for name in ["databricks-provider.ts", "pi-ai.mjs", "oauth-callback.ts", "oauth-callback.html", "pi-hermes-skills/index.ts"] {
                let file = root.appending(path: name)
                #expect(try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true)
                #expect(file.resolvingSymlinksInPath() == file)
            }
        }
    }
#endif
