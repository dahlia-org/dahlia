import AppKit
import DahliaDomain
import DahliaFoundation
import SwiftUI

package enum DahliaTypography {
    package static let defaultBaseSize: CGFloat = 14
    package static let baseSizeUserDefaultsKey = "interfaceTextSize"
    package static let baseSizeOptions = [12, 13, 14, 15, 16, 17, 18]

    /// The text size chosen in Appearance. Read from defaults, as `L10n` reads the language, so every style follows it.
    package static var baseSize: CGFloat { PreferencesAccess().withDefaults { baseSize(in: $0) } }

    package static func baseSize(in defaults: UserDefaults) -> CGFloat {
        resolvedBaseSize(defaults.integer(forKey: baseSizeUserDefaultsKey))
    }

    package static func resolvedBaseSize(_ stored: Int) -> CGFloat {
        baseSizeOptions.contains(stored) ? CGFloat(stored) : defaultBaseSize
    }

    package static func size(offset: CGFloat = 0, relativeTo baseSize: CGFloat = Self.baseSize) -> CGFloat {
        baseSize + offset
    }
}

package extension Font {
    static var dahliaBody: Font { .system(size: DahliaTypography.size()) }
    static var dahliaHeadline: Font { .dahliaBody.bold() }
    static var dahliaSecondary: Font { .system(size: DahliaTypography.size(offset: -2)) }
    static var dahliaSectionHeader: Font { .dahliaSecondary.weight(.medium) }
    static var dahliaTitle3: Font { .system(size: DahliaTypography.size(offset: 1)) }
    static var dahliaTitle2: Font { .system(size: DahliaTypography.size(offset: 3)) }
    static var dahliaTitle: Font { .system(size: DahliaTypography.size(offset: 8)) }
    static var dahliaLargeTitle: Font { .system(size: DahliaTypography.size(offset: 12)) }
}

package extension NSFont {
    static var dahliaBody: NSFont { .systemFont(ofSize: DahliaTypography.size()) }
    static var dahliaHeadline: NSFont { .boldSystemFont(ofSize: DahliaTypography.size()) }
    static var dahliaSecondary: NSFont { .systemFont(ofSize: DahliaTypography.size(offset: -2)) }
    static var dahliaTitle3: NSFont { .systemFont(ofSize: DahliaTypography.size(offset: 1)) }
}

private struct DahliaAppearanceModifier: ViewModifier {
    /// Re-applies the inherited body font when the text size changes.
    @Preference(UIPreferenceKeys.interfaceTextSize) private var baseSize = Int(DahliaTypography.defaultBaseSize)

    package func body(content: Content) -> some View {
        content
            .font(.system(size: DahliaTypography.resolvedBaseSize(baseSize)))
            .foregroundStyle(DahliaDesign.primaryTextColor)
            .labelStyle(DahliaFixedSymbolLabelStyle())
            .buttonBorderShape(.roundedRectangle(radius: DahliaDesign.Button.cornerRadius))
            // Buttons without their own style use the app's, not the native push button.
            .buttonStyle(.dahlia())
    }
}

package struct DahliaFixedSymbolLabelStyle: LabelStyle {
    package func makeBody(configuration: Configuration) -> some View {
        Label {
            configuration.title
        } icon: {
            configuration.icon
                .dahliaFixedSymbol()
        }
        .labelStyle(.automatic)
    }

    package init() {}
}

package struct DahliaFixedSymbolTitleAndIconLabelStyle: LabelStyle {
    package func makeBody(configuration: Configuration) -> some View {
        Label {
            configuration.title
        } icon: {
            configuration.icon
                .dahliaFixedSymbol()
        }
        .labelStyle(.titleAndIcon)
    }

    package init() {}
}

package extension View {
    func dahliaAppearance() -> some View {
        modifier(DahliaAppearanceModifier())
    }

    func dahliaFixedSymbol() -> some View {
        font(.dahliaBody)
    }
}
