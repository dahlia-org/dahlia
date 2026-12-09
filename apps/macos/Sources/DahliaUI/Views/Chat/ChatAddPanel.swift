import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct ChatAddPanel: View {
    package let windowBounds: CGRect
    package let showsMeetingPicker: Bool
    package let showsConnectors: Bool
    package let meetingReferences: [ChatMeetingReference]
    package let highlightedMeetingID: UUID?
    package let mcpSettings: AgentMCPSettings
    package let onAttachImages: () -> Void
    package let onAddMeetingReference: () -> Void
    package let onSelectMeeting: (ChatMeetingReference) -> Void
    package let onOpenMCPSettings: () -> Void
    package var threadPicker: (() -> ChatThreadPicker)?
    package var onAddThreadReference: (() -> Void)?

    @State private var showsMCPServers = false

    package var body: some View {
        HStack(alignment: .bottom, spacing: ChatAddPanelLayout.submenuSpacing) {
            Group {
                if let threadPicker {
                    threadPicker()
                } else if showsMeetingPicker {
                    ChatMeetingPicker(
                        references: meetingReferences,
                        highlightedID: highlightedMeetingID,
                        onSelect: onSelectMeeting
                    )
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        ChatConfigurationRow(
                            title: L10n.attachChatImages,
                            isSelected: false,
                            leadingSystemImage: "photo",
                            action: onAttachImages
                        )
                        ChatConfigurationRow(
                            title: L10n.addMeetingReference,
                            isSelected: false,
                            leadingSystemImage: "text.document",
                            action: onAddMeetingReference
                        )
                        if let onAddThreadReference {
                            ChatConfigurationRow(
                                title: L10n.chatAddThreadReference,
                                isSelected: false,
                                leadingSystemImage: "bubble.left.and.bubble.right",
                                action: onAddThreadReference
                            )
                        }
                        if showsConnectors {
                            ChatConfigurationRow(
                                title: L10n.agentMCPs,
                                isSelected: showsMCPServers,
                                leadingSystemImage: "point.3.connected.trianglepath.dotted",
                                trailingSystemImage: "chevron.right",
                                action: { showsMCPServers.toggle() }
                            )
                        }
                    }
                    .padding(10)
                }
            }
            .frame(width: panelWidth)
            .frame(maxHeight: ChatAddPanelLayout.maximumHeight(windowBounds: windowBounds))
            .fixedSize(horizontal: false, vertical: true)
            .chatPanelStyle()

            if showsConnectors, showsMCPServers, !showsMeetingPicker, threadPicker == nil {
                ChatMCPServersView(settings: mcpSettings, onOpenSettings: onOpenMCPSettings)
                    .frame(width: panelWidth)
                    .frame(maxHeight: ChatAddPanelLayout.maximumHeight(windowBounds: windowBounds))
                    .fixedSize(horizontal: false, vertical: true)
                    .chatPanelStyle()
            }
        }
    }

    private var panelWidth: CGFloat {
        ChatAddPanelLayout.width(
            windowBounds: windowBounds,
            showsSubmenu: showsConnectors && showsMCPServers && !showsMeetingPicker && threadPicker == nil
        )
    }
}
