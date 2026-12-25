import DahliaFoundation
import SwiftUI

package struct AppearanceSelectionView: View {
    @Binding var selection: AppAppearance
    @State private var hovered: AppAppearance?
    @Environment(\.dahliaColorTheme) private var theme

    package var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(AppAppearance.allCases) { appearance in
                Button {
                    selection = appearance
                } label: {
                    VStack(spacing: 8) {
                        preview(appearance)
                            .frame(height: 90)
                            .clipShape(.rect(cornerRadius: 6))
                            .accessibilityHidden(true)
                        Text(appearance.displayName)
                            .font(.dahliaBody)
                            .frame(maxWidth: .infinity)
                    }
                    .selectionCard(isSelected: selection == appearance, isHovered: hovered == appearance)
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? appearance : nil }
                .accessibilityLabel(appearance.displayName)
                .accessibilityAddTraits(selection == appearance ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.appearance)
    }

    private func preview(_ appearance: AppAppearance) -> some View {
        GeometryReader { geometry in
            ZStack {
                miniature(isDark: appearance == .dark)
                if appearance == .system {
                    miniature(isDark: true)
                        .mask(alignment: .trailing) {
                            Rectangle().frame(width: geometry.size.width / 2)
                        }
                }
            }
        }
    }

    private func miniature(isDark: Bool) -> some View {
        let palette = theme.palette(isDark: isDark)
        let accent = Color(rgb: palette.accent)
        return HStack(spacing: 0) {
            VStack(spacing: 4) {
                Capsule().fill(.gray.opacity(0.12))
                    .overlay { Capsule().strokeBorder(.gray.opacity(0.3)) }
                Capsule().fill(.gray.opacity(0.12))
                Capsule().fill(.gray.opacity(0.2))
                Capsule().fill(.gray.opacity(0.2))
            }
            .frame(height: 40)
            .padding(8)
            .frame(width: 42)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(surface(isDark ? Color(white: 0.13) : Color(white: 0.94), palette: palette))

            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(.gray.opacity(0.18)).frame(height: 9).padding(.leading, 36)
                Capsule().fill(.gray.opacity(0.3)).frame(height: 5).padding(.trailing, 16)
                Capsule().fill(.gray.opacity(0.2)).frame(height: 5).padding(.trailing, 32)
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(.gray.opacity(0.3))
                    .frame(height: 16)
                    .overlay(alignment: .trailing) {
                        Circle().fill(accent).frame(width: 8).padding(.trailing, 6)
                    }
            }
            .padding(10)
        }
        .background(surface(isDark ? Color(white: 0.08) : .white, palette: palette))
    }

    private func surface(_ base: Color, palette: AppColorTheme.Palette) -> some View {
        base.overlay(Color(rgb: palette.accent).opacity(palette.surfaceTint))
    }

    package init(selection: Binding<AppAppearance>) {
        _selection = selection
    }
}

/// Each theme as its light and dark swatch, three to a row; rings mark the selected pair.
package struct ColorThemeSelectionView: View {
    @Binding var selection: AppColorTheme
    @State private var hovered: AppColorTheme?

    package var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3), spacing: 12) {
            ForEach(AppColorTheme.allCases) { theme in
                Button {
                    selection = theme
                } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            swatch(theme.light, isDark: false, isSelected: selection == theme)
                            swatch(theme.dark, isDark: true, isSelected: selection == theme)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .accessibilityHidden(true)
                        Text(theme.displayName)
                            .font(.dahliaBody)
                    }
                    .selectionCard(isSelected: selection == theme, isHovered: hovered == theme)
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? theme : nil }
                .accessibilityLabel(theme.displayName)
                .accessibilityAddTraits(selection == theme ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.colorTheme)
    }

    private func swatch(_ palette: AppColorTheme.Palette, isDark: Bool, isSelected: Bool) -> some View {
        let accent = Color(rgb: palette.accent)
        return Circle()
            .fill(isDark ? Color(white: 0.11) : Color(white: 0.97))
            .overlay(Circle().fill(RadialGradient(
                colors: [accent.opacity(0.9), accent.opacity(0.32), .clear],
                center: isDark ? UnitPoint(x: 0.24, y: 0.82) : UnitPoint(x: 0.72, y: 0.22),
                startRadius: 1, endRadius: 36
            )))
            .overlay(Circle().fill(RadialGradient(
                colors: [accent.opacity(0.42), .clear],
                center: isDark ? .topTrailing : .bottomLeading,
                startRadius: 0, endRadius: 31
            )))
            .overlay { Circle().strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) }
            .frame(width: 44, height: 44)
            .padding(4)
            .overlay {
                if isSelected {
                    Circle().strokeBorder(Color.accentColor, lineWidth: 2)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isSelected {
                    Image(systemName: isDark ? "moon.fill" : "sun.max.fill")
                        .font(.dahliaSecondary)
                        .imageScale(.small)
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .background(.background, in: .circle)
                        .overlay { Circle().strokeBorder(.primary.opacity(0.15), lineWidth: 0.5) }
                }
            }
    }

    package init(selection: Binding<AppColorTheme>) {
        _selection = selection
    }
}

private extension View {
    func selectionCard(isSelected: Bool, isHovered: Bool) -> some View {
        padding(8)
            .background(isSelected ? Color.accentColor.opacity(0.08) : .clear, in: .rect(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        isSelected ? Color.accentColor : .secondary.opacity(isHovered ? 0.6 : 0.2),
                        lineWidth: isSelected ? 2 : 1
                    )
            }
            .contentShape(.rect(cornerRadius: 10))
    }
}
