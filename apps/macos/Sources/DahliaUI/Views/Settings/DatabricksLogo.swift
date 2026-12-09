import AppKit
import DahliaFoundation
import SwiftUI

package extension NSImage {
    /// The bundled Databricks logo, marking Databricks accounts and sign-in.
    static func databricksLogo(resources: ResourceLocator) -> NSImage {
        resources.url(forResource: "ProviderDatabricks", withExtension: "svg").flatMap(Self.init(contentsOf:))
            ?? Self(systemSymbolName: "server.rack", accessibilityDescription: nil) ?? Self()
    }
}

@MainActor package extension Image {
    static func databricksLogo(resources: ResourceLocator) -> Image { Image(nsImage: .databricksLogo(resources: resources)) }

    /// The bundled OpenAI mark, drawn in the text color so it shows in dark mode too.
    static func openAILogo(resources: ResourceLocator) -> Image { providerLogo("ProviderOpenAI", resources: resources) }

    /// The bundled Claude mark (Font Awesome Free, CC BY 4.0; see `ProviderAnthropic-LICENSE.txt`).
    static func anthropicLogo(resources: ResourceLocator) -> Image { providerLogo("ProviderAnthropic", resources: resources, isTemplate: false) }

    static func googleLogo(resources: ResourceLocator) -> Image {
        if let image = resources.image(forResource: "ProviderGoogle") {
            Image(nsImage: image).renderingMode(.original)
        } else {
            Image(systemName: "person.crop.circle")
        }
    }

    /// The Pi mark, rendered in the current text color; see `ProviderPi-LICENSE.txt`.
    @MainActor internal static func piLogo(resources: ResourceLocator) -> Image { providerLogo("ProviderPi", resources: resources) }

    private static func providerLogo(_ name: String, resources: ResourceLocator, isTemplate: Bool = true) -> Image {
        guard let image = resources.url(forResource: name, withExtension: "svg").flatMap(NSImage.init(contentsOf:)) else {
            return Image(systemName: "circle.hexagongrid")
        }
        image.isTemplate = isTemplate
        return Image(nsImage: image)
    }
}
