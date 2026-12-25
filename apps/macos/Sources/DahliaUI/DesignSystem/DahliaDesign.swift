import AppKit
import SwiftUI

package enum DahliaDesign {
    package enum Button {
        package enum InteractionState: CaseIterable {
            case normal
            case hovered
            case pressed
        }

        /// A rounded rectangle, not a pill: at a button's height a larger radius closes into a capsule.
        package static let cornerRadius: CGFloat = 6
    }

    package enum Highlight {
        package static let compactCornerRadius: CGFloat = 8
        package static let regularCornerRadius: CGFloat = 12
    }

    package enum HoverHelp {
        package static let cornerRadius: CGFloat = 12
    }

    package enum HoverCard {
        package static let cornerRadius: CGFloat = 12
    }

    package enum Card {
        package static let compactCornerRadius: CGFloat = 8
        package static let regularCornerRadius: CGFloat = 12
    }

    package enum Field {
        package static let cornerRadius: CGFloat = 8
    }

    package enum Feedback {
        package static let cornerRadius: CGFloat = 6
    }

    package enum Media {
        package static let cornerRadius: CGFloat = 8
    }

    package static let sidebarHighlightColor = Color.primary.opacity(0.10)
    package static let contentHighlightColor = Color.primary.opacity(0.05)
    package static let chipHoverColor = Color.primary.opacity(0.10)
    /// The app's accent: the fill of primary buttons and switches, and the text on primary buttons, from the theme's palette for
    /// the drawing appearance.
    package enum Accent {
        package static func fill(_ theme: AppColorTheme) -> NSColor { fills[theme]! }
        package static func onFill(_ theme: AppColorTheme) -> NSColor { onFills[theme]! }

        private static let fills = themed { NSColor(rgb: $0.accent) }
        private static let onFills = themed { NSColor(rgb: $0.onAccent) }
    }

    /// The SwiftUI accent (`Color.accentColor` and `.tint`). Dahlia keeps the system's accent for selection, links, and progress;
    /// its monochrome fill is only for buttons and switches.
    package static func accentColor(for theme: AppColorTheme) -> Color? {
        theme == .dahlia ? nil : accentColors[theme]
    }

    private static let accentColors = AppColorTheme.allCases.reduce(into: [AppColorTheme: Color]()) {
        $0[$1] = Color(nsColor: Accent.fill($1))
    }

    package static func windowBackgroundColor(for theme: AppColorTheme) -> Color { windowBackgroundColors[theme]! }

    private static let windowBackgroundColors = AppColorTheme.allCases.reduce(into: [AppColorTheme: Color]()) { colors, theme in
        guard theme.light.surfaceTint > 0 || theme.dark.surfaceTint > 0 else {
            colors[theme] = Color(nsColor: .windowBackgroundColor)
            return
        }
        colors[theme] = Color(nsColor: NSColor(name: nil) { appearance in
            let palette = theme.palette(isDark: isDark(appearance))
            var base = NSColor.windowBackgroundColor
            appearance.performAsCurrentDrawingAppearance { base = NSColor.windowBackgroundColor.usingColorSpace(.sRGB) ?? base }
            return base.blended(withFraction: palette.surfaceTint, of: NSColor(rgb: palette.accent)) ?? base
        })
    }

    /// One dynamic color per theme, for the identity reason given at `primaryButtonBackgroundColor`.
    private static func themed(_ color: @escaping @Sendable (AppColorTheme.Palette) -> NSColor) -> [AppColorTheme: NSColor] {
        AppColorTheme.allCases.reduce(into: [AppColorTheme: NSColor]()) { colors, theme in
            colors[theme] = NSColor(name: nil) { color(theme.palette(isDark: isDark($0))) }
        }
    }

    /// Hover and press move the accent toward the window's background, so any accent keeps its feedback.
    package static func primaryButtonBackgroundNSColor(for state: Button.InteractionState, theme: AppColorTheme) -> NSColor {
        NSColor(name: nil) { appearance in
            let accent = Accent.fill(theme)
            var fill = accent
            appearance.performAsCurrentDrawingAppearance { fill = accent.usingColorSpace(.sRGB) ?? accent }
            let fraction: CGFloat = switch state {
            case .normal: 0
            case .hovered: 0.12
            case .pressed: 0.22
            }
            return fill.blended(withFraction: fraction, of: isDark(appearance) ? .black : .white) ?? fill
        }
    }

    private static func isDark(_ appearance: NSAppearance) -> Bool {
        [.darkAqua, .accessibilityHighContrastDarkAqua].contains(
            appearance.bestMatch(from: [.accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua, .darkAqua, .aqua])
        )
    }

    /// One instance per theme and state. A dynamic `NSColor` compares by identity, so a new one on every body evaluation never
    /// equals the last; every button and switch then reported a changed style on each pass, and a settings page could stop
    /// converging and hang the main thread.
    package static func primaryButtonBackgroundColor(for state: Button.InteractionState, theme: AppColorTheme) -> Color {
        primaryButtonBackgroundColors[theme]![state]!
    }

    private static let primaryButtonBackgroundColors = AppColorTheme.allCases.reduce(
        into: [AppColorTheme: [Button.InteractionState: Color]]()
    ) { colors, theme in
        colors[theme] = Dictionary(uniqueKeysWithValues: Button.InteractionState.allCases.map {
            ($0, Color(nsColor: primaryButtonBackgroundNSColor(for: $0, theme: theme)))
        })
    }

    package static func primaryButtonForegroundColor(_ theme: AppColorTheme) -> Color { primaryButtonForegroundColors[theme]! }

    private static let primaryButtonForegroundColors = AppColorTheme.allCases.reduce(into: [AppColorTheme: Color]()) {
        $0[$1] = Color(nsColor: Accent.onFill($1))
    }

    /// Orca's secondary button: the content background (white in light mode), set off by its border. Hover and press
    /// move it toward the text color. One instance per state, as for the primary button.
    package static func secondaryButtonBackgroundColor(for state: Button.InteractionState) -> Color {
        secondaryButtonBackgroundColors[state]!
    }

    private static let secondaryButtonBackgroundColors = Dictionary(uniqueKeysWithValues: Button.InteractionState.allCases.map { state in
        (state, Color(nsColor: NSColor(name: nil) { appearance in
            var base = NSColor.controlBackgroundColor
            appearance.performAsCurrentDrawingAppearance { base = NSColor.controlBackgroundColor.usingColorSpace(.sRGB) ?? base }
            let fraction: CGFloat = switch state {
            case .normal: 0
            case .hovered: 0.06
            case .pressed: 0.10
            }
            return base.blended(withFraction: fraction, of: isDark(appearance) ? .white : .black) ?? base
        }))
    })

    package static let primaryTextNSColor = adaptiveTextColor(
        light: NSColor(srgbRed: 26 / 255, green: 28 / 255, blue: 31 / 255, alpha: 1),
        dark: NSColor(srgbRed: 223 / 255, green: 223 / 255, blue: 223 / 255, alpha: 1),
        increasedContrast: .labelColor
    )
    package static let secondaryTextNSColor = adaptiveTextColor(
        light: NSColor(srgbRed: 117 / 255, green: 118 / 255, blue: 119 / 255, alpha: 1),
        dark: NSColor(srgbRed: 180 / 255, green: 180 / 255, blue: 180 / 255, alpha: 1),
        increasedContrast: .secondaryLabelColor
    )
    package static let optionalTextNSColor = adaptiveTextColor(
        light: NSColor(srgbRed: 145 / 255, green: 145 / 255, blue: 147 / 255, alpha: 1),
        dark: NSColor(srgbRed: 144 / 255, green: 144 / 255, blue: 144 / 255, alpha: 1),
        increasedContrast: .tertiaryLabelColor
    )
    package static let primaryTextColor = Color(nsColor: primaryTextNSColor)
    package static let secondaryTextColor = Color(nsColor: secondaryTextNSColor)
    package static let optionalTextColor = Color(nsColor: optionalTextNSColor)
    package static let sidebarPrimaryTextColor = Color(nsColor: adaptiveTextColor(
        light: NSColor(srgbRed: 58 / 255, green: 60 / 255, blue: 62 / 255, alpha: 1),
        dark: NSColor(srgbRed: 198 / 255, green: 197 / 255, blue: 198 / 255, alpha: 1),
        increasedContrast: .labelColor
    ))
    package static let sidebarSecondaryTextColor = Color(nsColor: adaptiveTextColor(
        light: NSColor(srgbRed: 165 / 255, green: 165 / 255, blue: 165 / 255, alpha: 1),
        dark: NSColor(srgbRed: 135 / 255, green: 129 / 255, blue: 129 / 255, alpha: 1),
        increasedContrast: .secondaryLabelColor
    ))
    package static let sidebarRowVerticalPadding: CGFloat = 3
    package static let sidebarNavigationVerticalPadding: CGFloat = 8
    package static let projectSidebarRowHighlightVerticalOutset: CGFloat = 4
    package static let sidebarHoverCardWidth: CGFloat = 280

    package static func meetingSidebarRowHighlightVerticalOutset(for rowStyle: MeetingSidebarRowStyle) -> CGFloat {
        rowStyle == .compact ? 4 : 3
    }

    package static let windowHeaderHeight: CGFloat = 32
    package static let windowHeaderHorizontalPadding: CGFloat = 12
    package static let windowControlsLeadingInset: CGFloat = 68
    package static let windowHeaderControlSize: CGFloat = 28
    package static let windowHeaderGroupSpacing: CGFloat = 4
    package static let windowHeaderHelpHorizontalInset: CGFloat = 8

    package static let paragraphLineSpacing: CGFloat = 3
    package static let listItemSpacing: CGFloat = 6
    package static let blockSpacing: CGFloat = 14
    package static let sectionHeadingTopPadding: CGFloat = 12

    package static let chipHorizontalPadding: CGFloat = 8
    package static let chipVerticalPadding: CGFloat = 3.5
    package static let chipTintOpacity = 0.10
    package static let chipSpacing: CGFloat = 6
    package static let chipRowSpacing: CGFloat = 7

    package static let timestampChipHorizontalPadding: CGFloat = 5
    package static let timestampChipVerticalPadding: CGFloat = 1.5
    package static let timestampChipBackgroundOpacity = 0.05

    package static let tabHorizontalPadding: CGFloat = 12
    package static let tabVerticalPadding: CGFloat = 7
    package static let tabIndicatorHeight: CGFloat = 2

    package static let detailHorizontalPadding: CGFloat = 24
    package static let detailTopPadding = windowHeaderHeight + 32
    package static let tabContentInset: CGFloat = 16

    private static func adaptiveTextColor(
        light: NSColor,
        dark: NSColor,
        increasedContrast: NSColor
    ) -> NSColor {
        NSColor(name: nil) { appearance in
            switch appearance.bestMatch(from: [
                .accessibilityHighContrastDarkAqua,
                .accessibilityHighContrastAqua,
                .darkAqua,
                .aqua,
            ]) {
            case .accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua:
                increasedContrast
            case .darkAqua:
                dark
            default:
                light
            }
        }
    }

    package static func sidebarHighlightOpacity(for contrast: ColorSchemeContrast) -> Double {
        contrast == .increased ? 0.20 : 0.10
    }
}

private struct DahliaChipSurface: ViewModifier {
    package let isHovered: Bool
    package let tint: Color?

    package func body(content: Content) -> some View {
        content
            .padding(.horizontal, DahliaDesign.chipHorizontalPadding)
            .padding(.vertical, DahliaDesign.chipVerticalPadding)
            .background {
                Capsule()
                    .fill(surfaceColor)
            }
    }

    private var surfaceColor: Color {
        if isHovered {
            return DahliaDesign.chipHoverColor
        }
        if let tint {
            return tint.opacity(DahliaDesign.chipTintOpacity)
        }
        return DahliaDesign.contentHighlightColor
    }
}

package extension View {
    func dahliaSidebarHoverHighlight(
        isHovered: Bool,
        isSelected: Bool = false,
        verticalOutset: CGFloat = 0.5
    ) -> some View {
        modifier(DahliaSidebarHoverHighlightModifier(
            isHovered: isHovered,
            isSelected: isSelected,
            verticalOutset: verticalOutset
        ))
    }

    func dahliaChipSurface(isHovered: Bool = false, tint: Color? = nil) -> some View {
        modifier(DahliaChipSurface(isHovered: isHovered, tint: tint))
    }

    func dahliaSidebarHoverCard(width: CGFloat = DahliaDesign.sidebarHoverCardWidth) -> some View {
        modifier(DahliaSidebarHoverCardModifier(width: width))
    }

    func dahliaCardSurface() -> some View {
        background(
            Color(nsColor: .controlBackgroundColor),
            in: .rect(cornerRadius: DahliaDesign.Card.regularCornerRadius)
        )
        .overlay {
            RoundedRectangle(cornerRadius: DahliaDesign.Card.regularCornerRadius)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
        }
    }
}

private struct DahliaSidebarHoverCardModifier: ViewModifier {
    package let width: CGFloat

    package func body(content: Content) -> some View {
        content
            .font(.dahliaBody)
            .foregroundStyle(DahliaDesign.primaryTextColor)
            .padding(12)
            .frame(width: width, alignment: .leading)
            .background(.dahliaWindowBackground, in: .rect(cornerRadius: DahliaDesign.HoverCard.cornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: DahliaDesign.HoverCard.cornerRadius)
                    .strokeBorder(.primary.opacity(0.2), lineWidth: 1)
            }
            .containerShape(.rect(cornerRadius: DahliaDesign.HoverCard.cornerRadius))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
            .fixedSize(horizontal: false, vertical: true)
    }

}

private struct DahliaSidebarHoverHighlightModifier: ViewModifier {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    package let isHovered: Bool
    package let isSelected: Bool
    package let verticalOutset: CGFloat

    package func body(content: Content) -> some View {
        let opacity = DahliaDesign.sidebarHighlightOpacity(for: colorSchemeContrast)
        let color = isSelected || isHovered ? Color.primary.opacity(opacity) : Color.clear

        content
            .background {
                RoundedRectangle(cornerRadius: DahliaDesign.Highlight.compactCornerRadius)
                    .fill(color)
                    .padding(.vertical, -verticalOutset)
                    .padding(.horizontal, -6)
            }
            .background(NativeListSelectionHighlightSuppressor())
    }

}

private struct NativeListSelectionHighlightSuppressor: NSViewRepresentable {
    package func makeNSView(context _: Context) -> NSView {
        SuppressorView()
    }

    package func updateNSView(_: NSView, context _: Context) {}

    private final class SuppressorView: NSView {
        override package func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()

            var ancestor = superview
            while let view = ancestor {
                if let tableView = view as? NSTableView {
                    tableView.selectionHighlightStyle = .none
                    return
                }
                ancestor = view.superview
            }
        }
    }
}
