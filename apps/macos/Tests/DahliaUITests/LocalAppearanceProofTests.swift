@testable import DahliaUI
#if canImport(Testing)
    import AppKit
    import SwiftUI
    import Testing

    @MainActor
    struct LocalAppearanceProofTests {
        @Test(arguments: [CGFloat(450), CGFloat(700)])
        func eachThemeHasADistinctVisibleSelection(width: CGFloat) throws {
            var selections = Set<Data>()
            for theme in AppColorTheme.allCases {
                let picker = ColorThemeSelectionView(selection: .constant(theme)).frame(width: width)
                let image = try #require(ImageRenderer(content: picker).nsImage)
                selections.insert(try #require(image.tiffRepresentation))
            }
            #expect(selections.count == AppColorTheme.allCases.count)
        }
    }
#endif
