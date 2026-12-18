import DahliaFoundation
import SwiftUI

package struct ChatHeader: View {
    package let title: String
    package let showsHistory: Bool
    package let hasConversation: Bool
    package let onBack: () -> Void
    package let onNewChat: () -> Void
    package let onShowFullScreen: (() -> Void)?
    package let reservesSidebarToggle: Bool
    package let reservesWindowControls: Bool
    package let leadingInset: CGFloat
    package var showsTitle = true
    package var showsNewChatButton = true
    package var parentTitle: String?
    package var onOpenParent: (() -> Void)?
    /// An agent's thread reads `Agents / <its icon and name>` instead of `Dahlia AI / <title>`.
    package var agent: AgentRecord?
    package var onOpenAgent: (() -> Void)?
    /// Intake threads show their configured source name with an intake icon.
    package var intakeSourceName: String?
    var agentViews: AgentViewBreadcrumb?
    @State private var isParentHovered = false
    @State private var breadcrumbHoverSession = BreadcrumbHoverSession()

    package var body: some View {
        DahliaWindowHeader(reservesWindowControls: reservesWindowControls) {
            if leadingInset > 0 {
                Color.clear
                    .frame(width: leadingInset - DahliaDesign.windowHeaderGroupSpacing)
                    .accessibilityHidden(true)
            }

            if showsHistory {
                DahliaWindowHeaderIconButton(
                    label: L10n.back,
                    systemImage: "chevron.left",
                    action: onBack
                )
            }

            if showsTitle, let agent {
                HStack(spacing: 8) {
                    Text(L10n.agentBots)
                        .fixedSize()
                    Text("/")
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                        .accessibilityHidden(true)
                    if let onOpenAgent {
                        BreadcrumbSwitcher(
                            title: agent.name,
                            icon: AgentAvatarView(avatar: agent.avatar, color: agent.color, size: DahliaTypography.size(offset: 4)),
                            sectionTitle: L10n.agentBots,
                            action: onOpenAgent
                        ) {
                            AgentBreadcrumbList()
                        }
                        .layoutPriority(-1)
                    } else {
                        agentLabel(agent)
                            .layoutPriority(-1)
                    }
                    if let intakeSourceName {
                        Text("/")
                            .foregroundStyle(DahliaDesign.secondaryTextColor)
                            .accessibilityHidden(true)
                        Image(systemName: "tray.and.arrow.down")
                            .dahliaFixedSymbol()
                            .foregroundStyle(DahliaDesign.secondaryTextColor)
                            .accessibilityHidden(true)
                        Text(L10n.chatIntakeSource(intakeSourceName))
                            .foregroundStyle(DahliaDesign.secondaryTextColor)
                            .lineLimit(1)
                            .layoutPriority(-1)
                    }
                }
                .font(.dahliaBody)
                .foregroundStyle(DahliaDesign.primaryTextColor)
            } else if showsTitle {
                HStack(spacing: 8) {
                    Image(systemName: "message")
                        .dahliaFixedSymbol()
                        .accessibilityHidden(true)
                    Text(L10n.dahliaAI)
                        .fixedSize()
                }
                .font(.dahliaBody)
                .foregroundStyle(DahliaDesign.primaryTextColor)

                if showsHistory || hasConversation || parentTitle != nil {
                    if !showsHistory, let parentTitle, let onOpenParent {
                        Text("/")
                            .foregroundStyle(DahliaDesign.secondaryTextColor)
                            .accessibilityHidden(true)
                        Button(action: onOpenParent) {
                            Text(parentTitle)
                                .font(.dahliaBody)
                                .lineLimit(1)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 3)
                                .contentShape(.rect)
                                .background(isParentHovered ? DahliaDesign.contentHighlightColor : .clear, in: .rect(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                        .onHover { isParentHovered = $0 }
                        .layoutPriority(-1)
                    }
                    Text("/")
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                        .accessibilityHidden(true)
                    Text(showsHistory ? L10n.chatHistory : title)
                        .font(.dahliaBody)
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                        .lineLimit(1)
                        .layoutPriority(-1)
                }
            }

            if let agentViews {
                if showsTitle {
                    Text("/")
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                        .accessibilityHidden(true)
                }
                agentViews
                    .layoutPriority(-1)
            }

            Spacer(minLength: 8)

            if showsNewChatButton, !showsHistory, hasConversation {
                DahliaWindowHeaderIconButton(
                    label: L10n.newChat,
                    systemImage: "plus.message",
                    action: onNewChat
                )
            }

            if let onShowFullScreen {
                DahliaWindowHeaderIconButton(
                    label: L10n.showChatFullScreen,
                    systemImage: "arrow.up.left.and.arrow.down.right",
                    action: onShowFullScreen
                )
            }

            if reservesSidebarToggle {
                Color.clear
                    .frame(
                        width: DahliaDesign.windowHeaderControlSize,
                        height: DahliaDesign.windowHeaderControlSize
                    )
                    .accessibilityHidden(true)
            }
        }
        .environment(breadcrumbHoverSession)
    }

    private func agentLabel(_ agent: AgentRecord) -> some View {
        HStack(spacing: 8) {
            AgentAvatarView(avatar: agent.avatar, color: agent.color, size: DahliaTypography.size(offset: 4))
            Text(agent.name)
                .lineLimit(1)
        }
    }

}
