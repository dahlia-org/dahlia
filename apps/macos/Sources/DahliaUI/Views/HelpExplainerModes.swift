import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

package enum HelpModesMatrix {
    package enum Access { case full, partial, none }

    package struct Row {
        package let title: String
        package let caption: String
        package let systemImage: String
        package let tint: Color
        package let access: [Access]

    }

    package static var capabilities: [(title: String, systemImage: String)] {
        [
            (L10n.howItWorksModesRowFiles, "terminal"),
            (L10n.howItWorksModesRowDahlia, "calendar"),
            (L10n.howItWorksModesRowConnectors, "point.3.connected.trianglepath.dotted"),
            (L10n.howItWorksModesRowWeb, "globe"),
            (L10n.howItWorksModesRowSkills, "book"),
            (L10n.howItWorksModesRowMemory, "brain"),
            (L10n.howItWorksModesRowThreads, "bubble.left.and.text.bubble.right"),
            (L10n.howItWorksModesRowApproval, "square.and.arrow.up"),
        ]
    }

    package static var rows: [Row] {
        [
            Row(
                title: L10n.howItWorksModesRowChat,
                caption: L10n.howItWorksModesRowChatCaption,
                systemImage: "bubble.left.and.text.bubble.right",
                tint: .teal,
                access: [.full, .full, .full, .full, .full, .full, .partial, .full]
            ),
            Row(
                title: L10n.howItWorksModesColumnAgent,
                caption: L10n.howItWorksModesRowAgentCaption,
                systemImage: "person.crop.circle.badge.checkmark",
                tint: .purple,
                access: [.partial, .partial, .none, .none, .none, .partial, .full, .none]
            ),
            Row(
                title: L10n.howItWorksModesColumnIntake,
                caption: L10n.howItWorksModesRowIntakeCaption,
                systemImage: "tray.and.arrow.down",
                tint: .orange,
                access: [.none, .none, .partial, .none, .partial, .none, .none, .none]
            ),
        ]
    }
}

package struct ModesExplainer: View {
    private let capabilityWidth: CGFloat = 58

    package var body: some View {
        ExplainerLead(L10n.howItWorksModesLead)

        ExplainerDiagram { ModesMap() }
        ExplainerBody(L10n.howItWorksModesMapBody)

        ExplainerSection(title: L10n.howItWorksModesMatrixTitle) {
            ExplainerDiagram {
                Grid(alignment: .leading, horizontalSpacing: 2, verticalSpacing: 10) {
                    GridRow {
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                        ForEach(HelpModesMatrix.capabilities, id: \.title) { capability in
                            VStack(spacing: 4) {
                                Image(systemName: capability.systemImage)
                                Text(capability.title)
                                    .font(.dahliaSecondary)
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .foregroundStyle(.secondary)
                            .frame(width: capabilityWidth)
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isHeader)
                        }
                    }
                    ForEach(HelpModesMatrix.rows, id: \.title) { row in
                        Divider().gridCellUnsizedAxes(.horizontal)
                        GridRow {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: row.systemImage)
                                    .foregroundStyle(row.tint)
                                    .frame(width: DahliaTypography.size(offset: 6))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.title).font(.dahliaHeadline)
                                    Text(row.caption)
                                        .font(.dahliaSecondary)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityElement(children: .combine)
                            ForEach(row.access.indices, id: \.self) { index in
                                let capability = HelpModesMatrix.capabilities[index]
                                ExplainerCapabilityDot(
                                    capability.systemImage,
                                    tint: row.tint,
                                    isOn: row.access[index] != .none,
                                    isPartial: row.access[index] == .partial
                                )
                                .help(capability.title)
                                .frame(width: capabilityWidth)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("\(capability.title): \(accessTitle(row.access[index]))")
                                .gridCellAnchor(.center)
                            }
                        }
                    }
                }
            }
            HStack(spacing: 16) {
                ForEach([HelpModesMatrix.Access.full, .partial, .none], id: \.self) { access in
                    HStack(spacing: 6) {
                        ExplainerCapabilityDot("checkmark", tint: .teal, isOn: access != .none, isPartial: access == .partial)
                            .accessibilityHidden(true)
                        Text(accessTitle(access))
                            .font(.dahliaSecondary)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }

        ExplainerSection(title: L10n.howItWorksModesOtherTitle) {
            ExplainerBody(L10n.howItWorksModesOtherBody)
            ExplainerNote(L10n.howItWorksModesNote)
        }
    }

    private func accessTitle(_ access: HelpModesMatrix.Access) -> String {
        switch access {
        case .full: L10n.howItWorksModesAccessFull
        case .partial: L10n.howItWorksModesAccessPartial
        case .none: L10n.howItWorksModesAccessNone
        }
    }
}

/// Who can touch what: the outside world on top, Dahlia's own data below, and each way the AI runs in between.
/// A line is access (its heads show which way data moves); no line means no access.
package struct ModesMap: View {
    package var body: some View {
        VStack(spacing: 0) {
            ExplainerBand(
                systemImage: "globe",
                title: L10n.howItWorksModesMapExternal,
                caption: L10n.howItWorksModesMapExternalCaption,
                tint: .orange
            )
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ExplainerLink(towardTop: false, label: L10n.howItWorksModesMapReadOne)
                    empty
                    empty
                    empty
                    ExplainerLink(towardTop: true, towardBottom: true, label: L10n.howItWorksModesMapReadWrite)
                }
                GridRow {
                    node("tray.and.arrow.down", L10n.howItWorksModesColumnIntake, L10n.howItWorksModesMapIntakeCaption, .orange)
                    ExplainerFlow(forward: L10n.howItWorksModesMapEvent)
                    node(
                        "person.crop.circle.badge.checkmark",
                        L10n.howItWorksModesColumnAgent,
                        L10n.howItWorksModesMapAgentCaption,
                        .purple,
                        width: 112
                    )
                    ExplainerFlow(forward: L10n.howItWorksModesMapTask, backward: L10n.howItWorksModesMapResult)
                    ExplainerGroup(title: L10n.howItWorksModesMapSame, footer: L10n.howItWorksModesMapDifferences, tint: .teal) {
                        node("bubble.left.and.text.bubble.right", L10n.howItWorksModesMapWorker, L10n.howItWorksModesMapWorkerCaption, .teal)
                        node("bubble.left.and.text.bubble.right", L10n.howItWorksModesMapChat, L10n.howItWorksModesMapChatCaption, .teal)
                    }
                }
                GridRow {
                    empty
                    empty
                    ExplainerLink(towardTop: true, label: L10n.howItWorksModesMapRead)
                    empty
                    ExplainerLink(towardTop: true, towardBottom: true, label: L10n.howItWorksModesMapReadWrite)
                }
            }
            ExplainerBand(systemImage: "calendar", title: "Dahlia", caption: L10n.howItWorksModesMapDahliaCaption, tint: .green)
        }
    }

    private var empty: some View {
        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
    }

    private func node(_ systemImage: String, _ title: String, _ caption: String, _ tint: Color, width: CGFloat = 100) -> some View {
        ExplainerNode(systemImage: systemImage, title: title, caption: caption, tint: tint)
            .frame(width: width)
    }
}

package struct DahliaMCPExplainer: View {
    @Environment(\.resourceLocator) private var resources
    package let onOpenSettings: () -> Void

    package var body: some View {
        ExplainerLead(L10n.howItWorksMCPLead)

        ExplainerDiagram {
            HStack(spacing: 8) {
                VStack(spacing: 8) {
                    ExplainerStageLabel(L10n.howItWorksMCPClients)
                    ExplainerNode(systemImage: "terminal", title: "Claude Code · Codex", caption: L10n.howItWorksMCPClientsCaption, tint: .blue)
                    ExplainerNode(
                        systemImage: "bubble.left.and.bubble.right",
                        title: L10n.howItWorksMCPDahliaChat,
                        caption: L10n.howItWorksMCPDahliaChatCaption,
                        tint: .purple
                    )
                }
                ExplainerArrow(label: "MCP")
                VStack(spacing: 8) {
                    ExplainerStageLabel(L10n.howItWorksMCPOnMac)
                    ExplainerNode(image: mcpLogo, title: "dahlia-mcp", caption: L10n.howItWorksMCPHelperCaption, tint: .orange)
                }
                ExplainerArrow(label: L10n.howItWorksMCPRead)
                VStack(spacing: 6) {
                    ExplainerStageLabel(L10n.howItWorksMCPData)
                    ExplainerNode(
                        systemImage: "calendar",
                        title: L10n.howItWorksMCPMeetings,
                        caption: L10n.howItWorksMCPMeetingsCaption,
                        tint: .green
                    )
                    ExplainerNode(systemImage: "photo.on.rectangle", title: L10n.screenshots, tint: .green)
                    ExplainerNode(systemImage: "folder", title: L10n.howItWorksMCPProjects, tint: .green)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }

        ExplainerSection(title: L10n.howItWorksMCPAccessTitle) {
            ExplainerDiagram {
                HStack(spacing: 8) {
                    ExplainerChip(L10n.howItWorksMCPReadOnly, tint: .green)
                    ExplainerArrow(label: L10n.howItWorksMCPOptIn)
                    ExplainerChip(L10n.howItWorksMCPWrite, tint: .orange)
                }
            }
            ExplainerBody(L10n.howItWorksMCPAccessBody)
            ExplainerNote(L10n.howItWorksMCPNotShared)
        }

        ExplainerSection(title: L10n.howItWorksMCPSetupTitle) {
            ExplainerBody(L10n.howItWorksMCPSetupBody)
            Button(L10n.howItWorksMCPOpenSettings, action: onOpenSettings)
                .buttonStyle(.dahlia(.primary))
        }
    }

    private var mcpLogo: Image {
        if let icon = resources.image(forResource: "MCPLogo") {
            Image(nsImage: icon).renderingMode(.template)
        } else {
            Image(systemName: "point.3.connected.trianglepath.dotted")
        }
    }
}

// MARK: - Diagram vocabulary
