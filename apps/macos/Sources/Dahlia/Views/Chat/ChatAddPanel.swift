import SwiftUI

struct ChatAddPanel: View {
    let windowBounds: CGRect
    let showsMeetingPicker: Bool
    let showsConnectors: Bool
    let meetingReferences: [ChatMeetingReference]
    let highlightedMeetingID: UUID?
    let mcpSettings: AgentMCPSettings
    let onAttachImages: () -> Void
    let onAddMeetingReference: () -> Void
    let onSelectMeeting: (ChatMeetingReference) -> Void
    let onOpenMCPSettings: () -> Void
    var threadPicker: (() -> ChatThreadPicker)?
    var onAddThreadReference: (() -> Void)?

    @State private var showsMCPServers = false

    var body: some View {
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
