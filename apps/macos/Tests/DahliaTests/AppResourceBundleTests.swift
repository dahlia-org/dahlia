#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import Testing
    @testable import Dahlia

    struct AppResourceBundleTests {
        @Test
        func swiftPMRunnerResolvesTheAppOwnedResourcesAfterUIMoves() throws {
            let bundle = try #require(ResourceLocator.application.bundle)
            #expect(bundle.bundleURL.lastPathComponent == "Dahlia_Dahlia.bundle")
            for name in ["chat-surface", "transcript-surface", "document-editor", "canvas-surface", "slides-surface"] {
                #expect(bundle.url(forResource: name, withExtension: "html") != nil)
            }
        }
    }
#endif
