import DahliaFoundation
import SwiftUI

/// The app's colors, chosen independently of `AppAppearance`: each theme pairs a light and a dark palette, and the window's
/// appearance picks one. Stored on this Mac and shared by all windows.
package enum AppColorTheme: String, CaseIterable, Identifiable, Sendable {
    case dahlia
    case chat
    case grove
    case ocean
    case ember
    case iris

    package struct Palette: Equatable, Sendable {
        /// sRGB `0xRRGGBB` of primary buttons, switches, checkboxes, and the SwiftUI accent.
        package let accent: UInt32
        package let onAccent: UInt32
        /// The share of the accent mixed into window backgrounds; 0 keeps the system's window color.
        package let surfaceTint: CGFloat
    }

    package static let userDefaultsKey = "appColorTheme"

    package var id: String { rawValue }

    package var displayName: String {
        switch self {
        case .dahlia: L10n.colorThemeDahlia
        case .chat: L10n.colorThemeChat
        case .grove: L10n.colorThemeGrove
        case .ocean: L10n.colorThemeOcean
        case .ember: L10n.colorThemeEmber
        case .iris: L10n.colorThemeIris
        }
    }

    /// Text on the accent keeps a 4.5:1 contrast through the hover and press shades (`DahliaTypographyTests`).
    package var light: Palette {
        switch self {
        case .dahlia: Palette(accent: 0x18181B, onAccent: 0xFFFFFF, surfaceTint: 0)
        case .chat: Palette(accent: 0x9D174D, onAccent: 0xFFFFFF, surfaceTint: 0.05)
        case .grove: Palette(accent: 0x0F4E28, onAccent: 0xFFFFFF, surfaceTint: 0.05)
        case .ocean: Palette(accent: 0x1E40AF, onAccent: 0xFFFFFF, surfaceTint: 0.05)
        case .ember: Palette(accent: 0x8A300F, onAccent: 0xFFFFFF, surfaceTint: 0.05)
        case .iris: Palette(accent: 0x6123C9, onAccent: 0xFFFFFF, surfaceTint: 0.05)
        }
    }

    package var dark: Palette {
        switch self {
        case .dahlia: Palette(accent: 0xECECEC, onAccent: 0x18181B, surfaceTint: 0)
        case .chat: Palette(accent: 0xF78DC3, onAccent: 0x2A0614, surfaceTint: 0.07)
        case .grove: Palette(accent: 0x4ADE80, onAccent: 0x03200F, surfaceTint: 0.07)
        case .ocean: Palette(accent: 0x74B0FB, onAccent: 0x061528, surfaceTint: 0.07)
        case .ember: Palette(accent: 0xFB923C, onAccent: 0x230E03, surfaceTint: 0.07)
        case .iris: Palette(accent: 0xB39DFB, onAccent: 0x170B2E, surfaceTint: 0.07)
        }
    }

    package func palette(isDark: Bool) -> Palette { isDark ? dark : light }
}

package extension EnvironmentValues {
    /// Set by `dahliaAppearance()` from the saved theme, so a change recolors views in place.
    @Entry var dahliaColorTheme = AppColorTheme.dahlia
}

/// The window background of the current theme: the system's window color with the theme's tint mixed in.
package struct DahliaWindowBackgroundStyle: ShapeStyle {
    package func resolve(in environment: EnvironmentValues) -> Color {
        DahliaDesign.windowBackgroundColor(for: environment.dahliaColorTheme)
    }
}

package extension ShapeStyle where Self == DahliaWindowBackgroundStyle {
    static var dahliaWindowBackground: DahliaWindowBackgroundStyle { DahliaWindowBackgroundStyle() }
}
