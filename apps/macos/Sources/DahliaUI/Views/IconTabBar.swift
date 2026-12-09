import SwiftUI

/// Notion-style tab bar: icon-only buttons, with the label shown only on the selected one.
package struct IconTabBar<Tab: Hashable>: View {
    package let tabs: [Tab]
    package let selection: Tab
    package let title: (Tab) -> String
    package let systemImage: (Tab) -> String
    /// A ⌃ shortcut per tab; nil leaves the tab without one.
    package var shortcutKey: (Tab) -> Character? = { _ in nil }
    package let onSelect: (Tab) -> Void

    package var body: some View {
        HStack(spacing: 4) {
            ForEach(tabs, id: \.self) { tab in
                IconTabButton(
                    title: title(tab),
                    systemImage: systemImage(tab),
                    shortcutKey: shortcutKey(tab),
                    isSelected: tab == selection
                ) { onSelect(tab) }
            }
            Spacer(minLength: 0)
        }
        .animation(.easeOut(duration: 0.15), value: selection)
    }

    package init(
        tabs: [Tab],
        selection: Tab,
        title: @escaping (Tab) -> String,
        systemImage: @escaping (Tab) -> String,
        shortcutKey: @escaping (Tab) -> Character? = { _ in nil },
        onSelect: @escaping (Tab) -> Void
    ) {
        self.tabs = tabs
        self.selection = selection
        self.title = title
        self.systemImage = systemImage
        self.shortcutKey = shortcutKey
        self.onSelect = onSelect
    }
}

private struct IconTabButton: View {
    package let title: String
    package let systemImage: String
    package let shortcutKey: Character?
    package let isSelected: Bool
    package let action: () -> Void

    @Environment(DahliaWindowHeaderHelpTimeline.self) private var helpTimeline: DahliaWindowHeaderHelpTimeline?
    @Environment(DahliaWindowHeaderHelpController.self) private var helpController
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var helpID = UUID()
    @State private var buttonFrame: CGRect = .zero
    @State private var isHovered = false

    package var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .dahliaFixedSymbol()
                if isSelected {
                    Text(title)
                        .lineLimit(1)
                }
            }
            .font(.dahliaBody)
            .foregroundStyle(DahliaDesign.sidebarPrimaryTextColor)
            .padding(.horizontal, 8)
            .frame(minHeight: 28)
            .background(
                isSelected || isHovered
                    ? Color.primary.opacity(DahliaDesign.sidebarHighlightOpacity(for: colorSchemeContrast))
                    : .clear,
                in: .rect(cornerRadius: DahliaDesign.Highlight.compactCornerRadius)
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(shortcutKey.map { KeyboardShortcut(KeyEquivalent($0), modifiers: .control) })
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { buttonFrame = $0 }
        .onHover { isHovering in
            isHovered = isHovering
            if isHovering {
                // Below, because above would cover the window header's controls.
                helpController.hoverBegan(
                    timeline: helpTimeline,
                    for: helpID,
                    label: title,
                    shortcut: shortcutKey.map { "⌃\($0)" },
                    buttonFrame: buttonFrame,
                    placesBelow: true
                )
            } else {
                helpController.hoverEnded(for: helpID)
            }
        }
        .onDisappear { helpController.hoverEnded(for: helpID) }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

}
