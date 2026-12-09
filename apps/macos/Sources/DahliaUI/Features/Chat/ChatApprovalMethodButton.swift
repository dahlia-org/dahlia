import DahliaFoundation
import SwiftUI

package struct ChatApprovalMethodButton: View {
    @Bindable var session: ChatSessionController

    @State private var isHovering = false
    @State private var isPresented = false
    @State private var windowBounds: CGRect = .zero

    package var body: some View {
        Button(action: togglePanel) {
            Label(session.approval.selectedApprovalMethod.title, systemImage: session.approval.selectedApprovalMethod.systemImage)
                .padding(.horizontal, 10)
                .frame(height: ChatDesign.controlSize)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .font(.dahliaBody)
        .foregroundStyle(DahliaDesign.secondaryTextColor)
        .lineLimit(1)
        .background(
            isHovering || isPresented ? DahliaDesign.contentHighlightColor : .clear,
            in: Capsule()
        )
        .onHover { isHovering = $0 }
        .dahliaHoverHelp(label: L10n.chatChangePermissions)
        .overlay(alignment: .bottomLeading) {
            if isPresented {
                ChatApprovalMethodPanel(
                    session: session,
                    selectedMethod: session.approval.selectedApprovalMethod,
                    width: panelWidth,
                    onDismiss: dismissPanel
                )
                .dismissOnOutsideClick(perform: dismissPanel)
                .offset(
                    x: ChatApprovalMethodPanelLayout.horizontalOffset(
                        windowBounds: windowBounds,
                        panelWidth: panelWidth
                    ),
                    y: -(ChatDesign.controlSize + ChatDesign.floatingPanelSpacing)
                )
                .zIndex(1)
            }
        }
        .onGeometryChange(for: CGRect.self) { geometry in
            geometry.bounds(of: .named(DahliaWindowHeaderHelpLayout.windowCoordinateSpaceName))
                ?? .zero
        } action: { bounds in
            windowBounds = bounds
        }
        .onExitCommand(perform: dismissPanel)
        .zIndex(isPresented ? 1 : 0)
    }

    private var panelWidth: CGFloat {
        ChatApprovalMethodPanelLayout.width(windowBounds: windowBounds)
    }

    private func togglePanel() {
        if isPresented {
            dismissPanel()
        } else {
            isPresented = true
        }
    }

    private func dismissPanel() {
        isPresented = false
    }
}
