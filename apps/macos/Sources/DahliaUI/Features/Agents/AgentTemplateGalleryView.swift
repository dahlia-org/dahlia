import DahliaFoundation
import SwiftUI

/// Keep the selected template and scroll positions while the creation card is open.
package struct AgentTemplateGalleryView: View {
    let model: AgentsModel

    @Environment(\.locale) private var locale
    @State private var selectedID: String?

    package var body: some View {
        GeometryReader { geometry in
            ZStack {
                DahliaModalBackdrop(action: model.cancelEditor)

                VStack(spacing: 0) {
                    header
                    Divider()
                    if let error = model.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                    HStack(spacing: 0) {
                        ScrollView {
                            VStack(spacing: 2) {
                                ForEach(model.templates) { row($0) }
                            }
                            .padding(12)
                        }
                        .frame(width: 340)
                        Divider()
                        if let template = model.templates.first(where: { $0.id == (selectedID ?? model.templates.first?.id) }) {
                            // Rebind the Return shortcut when the selection changes.
                            detail(template).id(template.id)
                        } else {
                            ScrollView {
                                if model.error == nil { ProgressView() }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
                .disabled(model.isBusy)
                .frame(width: min(820, geometry.size.width - 48), height: min(540, geometry.size.height - 48))
                .dahliaModalSurface()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task {
            await model.loadTemplates()
        }
        .transition(.identity)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(L10n.agentTemplateGallery)
                .font(.dahliaTitle3)
                .bold()
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            AgentPackageImportButton(model: model)
            Button { model.newAgent() } label: {
                Label(L10n.agentTemplateBlank, systemImage: "plus").padding(.vertical, 3)
            }
            .buttonStyle(.dahlia(.secondary))
            Button(L10n.close, systemImage: "xmark", action: model.cancelEditor)
                .labelStyle(.iconOnly)
                .dahliaFixedSymbol()
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help(L10n.close)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private func row(_ template: AgentTemplate) -> some View {
        let isSelected = template.id == (selectedID ?? model.templates.first?.id)
        return Button { selectedID = template.id } label: {
            HStack(spacing: 12) {
                AgentAvatarView(avatar: template.avatar, color: template.color, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(template.name).font(.dahliaHeadline).lineLimit(1)
                    Text(template.summary)
                        .font(.dahliaSecondary)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .modifier(SidebarNavigationRowModifier(isSelected: isSelected))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func detail(_ template: AgentTemplate) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    AgentAvatarView(avatar: template.avatar, color: template.color, size: 64)
                    Text(template.name).font(.dahliaTitle2).bold()
                }
                Text(template.summary)
                Button { model.apply(template) } label: {
                    Text(L10n.agentTemplateUse).frame(maxWidth: .infinity).padding(.vertical, 3)
                }
                .buttonStyle(.dahlia(.primary))
                .keyboardShortcut(.defaultAction)
                if !template.timers.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.agentTimers).font(.dahliaSectionHeader).foregroundStyle(.secondary)
                        Label(template.scheduleSummary(locale: locale), systemImage: "clock")
                            .font(.dahliaSecondary.weight(.medium))
                            .dahliaChipSurface()
                    }
                }
                if !template.sources.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.agentAlwaysOnSources).font(.dahliaSectionHeader).foregroundStyle(.secondary)
                        Text(template.sourceSummary)
                    }
                }
                AgentPackageConnectionsView(connectors: template.package.definition.connectors, connections: [:], bindings: [:])
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.agentWorkerTools).font(.dahliaSectionHeader).foregroundStyle(.secondary)
                    Text(AgentWorkerToolsList.summary(template.workerDeniedTools, servers: [], locale: locale))
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.agentBotSoul).font(.dahliaSectionHeader).foregroundStyle(.secondary)
                    Text(template.soul.trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(.dahliaSecondary)
                        .textSelection(.enabled)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DahliaDesign.contentHighlightColor, in: .rect(cornerRadius: 8))
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
