import DahliaFoundation
import SwiftUI

package struct MainSidebarMeetingNavigationRow: View {
    package let canCreateMeeting: Bool
    package let canStartQuickRecording: Bool
    package let onCreateMeeting: () -> Void
    package let onStartQuickRecording: () -> Void

    package var body: some View {
        HStack(spacing: 0) {
            Button(action: onCreateMeeting) {
                Label(L10n.createNewMeeting, systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canCreateMeeting)
            .help(L10n.createNewMeeting)

            MainSidebarNavigationAccessoryButton(
                title: L10n.quickRecording,
                systemImage: "bolt",
                isEnabled: canStartQuickRecording,
                action: onStartQuickRecording
            )
        }
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .modifier(SidebarNavigationRowModifier(isSelected: false))
        .coordinateSpace(name: DahliaWindowHeaderHelpLayout.coordinateSpaceName)
    }

    package init(
        canCreateMeeting: Bool,
        canStartQuickRecording: Bool,
        onCreateMeeting: @escaping () -> Void,
        onStartQuickRecording: @escaping () -> Void
    ) {
        self.canCreateMeeting = canCreateMeeting
        self.canStartQuickRecording = canStartQuickRecording
        self.onCreateMeeting = onCreateMeeting
        self.onStartQuickRecording = onStartQuickRecording
    }
}
