#if canImport(Testing)
    import Foundation
    import Testing
    @testable import DahliaUI

    struct AppResourceBundleTests {
        @Test
        func swiftPMRunnerResolvesTheAppOwnedResourcesAfterUIMoves() {
            let bundle = Bundle.appModule
            #expect(bundle.bundleURL.lastPathComponent == "Dahlia_Dahlia.bundle")
            for name in ["chat-surface", "transcript-surface", "document-editor", "canvas-surface", "slides-surface"] {
                #expect(bundle.url(forResource: name, withExtension: "html") != nil)
            }
        }
    }
#endif
