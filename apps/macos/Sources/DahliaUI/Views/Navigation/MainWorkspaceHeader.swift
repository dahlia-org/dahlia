import DahliaFoundation
import SwiftUI

package struct MainWorkspaceHeader: View {
    package let isVisible: Bool
    package let isSidebarVisible: Bool
    package let canGoBack: Bool
    package let canGoForward: Bool
    package let allowsWindowDragging: Bool
    package let onToggleSidebar: () -> Void
    package let onSearch: () -> Void
    package let onGoBack: () -> Void
    package let onGoForward: () -> Void

    package var body: some View {
        DahliaWindowHeader(
            reservesWindowControls: true,
            allowsWindowDragging: allowsWindowDragging,
            backgroundColor: .clear
        ) {
            if isVisible {
                DahliaWindowHeaderIconButton(
                    label: sidebarToggleLabel,
                    systemImage: "sidebar.left",
                    helpShortcut: "⌘B",
                    action: onToggleSidebar
                )
                .keyboardShortcut("b", modifiers: .command)

                DahliaWindowHeaderIconButton(
                    label: L10n.search,
                    systemImage: "magnifyingglass",
                    helpShortcut: "⌘F",
                    action: onSearch
                )
                .keyboardShortcut("f", modifiers: .command)

                HStack(spacing: DahliaDesign.windowHeaderGroupSpacing) {
                    DahliaWindowHeaderIconButton(
                        label: L10n.back,
                        systemImage: "arrow.backward",
                        helpShortcut: "⌘[",
                        action: onGoBack
                    )
                    .disabled(!canGoBack)
                    .keyboardShortcut("[", modifiers: .command)

                    DahliaWindowHeaderIconButton(
                        label: L10n.forward,
                        systemImage: "arrow.forward",
                        helpShortcut: "⌘]",
                        action: onGoForward
                    )
                    .disabled(!canGoForward)
                    .keyboardShortcut("]", modifiers: .command)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(width: Self.controlsWidth)
        .frame(maxWidth: .infinity, alignment: .leading)
        .allowsHitTesting(isVisible)
        .accessibilityHidden(!isVisible)
    }

    package static var controlsWidth: CGFloat {
        DahliaDesign.windowControlsLeadingInset
            + 4 * DahliaDesign.windowHeaderControlSize
            + 5 * DahliaDesign.windowHeaderGroupSpacing
            + 2 * DahliaDesign.windowHeaderHorizontalPadding
    }

    private var sidebarToggleLabel: String {
        isSidebarVisible ? L10n.hideSidebar : L10n.showSidebar
    }

    package init(
        isVisible: Bool,
        isSidebarVisible: Bool,
        canGoBack: Bool,
        canGoForward: Bool,
        allowsWindowDragging: Bool,
        onToggleSidebar: @escaping () -> Void,
        onSearch: @escaping () -> Void,
        onGoBack: @escaping () -> Void,
        onGoForward: @escaping () -> Void
    ) {
        self.isVisible = isVisible
        self.isSidebarVisible = isSidebarVisible
        self.canGoBack = canGoBack
        self.canGoForward = canGoForward
        self.allowsWindowDragging = allowsWindowDragging
        self.onToggleSidebar = onToggleSidebar
        self.onSearch = onSearch
        self.onGoBack = onGoBack
        self.onGoForward = onGoForward
    }
}
