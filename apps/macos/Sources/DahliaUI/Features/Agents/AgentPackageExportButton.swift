import AppKit
import DahliaAI
import DahliaFoundation
import SwiftUI
import UniformTypeIdentifiers

struct AgentPackageExportButton: View {
    let service: ChatSessionEngine
    let agent: AgentRecord
    @State private var snapshot: AgentPackage?
    @State private var error: String?
    @State private var isBusy = false

    var body: some View {
        Button(L10n.agentPackageExport, systemImage: "square.and.arrow.up") {
            isBusy = true
            Task {
                defer { isBusy = false }
                do { snapshot = try await service.exportAgentPackage(agent.id)
                    error = nil
                } catch { self.error = error.localizedDescription }
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.dahlia(.borderless))
        .dahliaHoverHelp(label: L10n.agentPackageExport)
        .accessibilityLabel(L10n.agentPackageExport)
        .disabled(isBusy)
        .popover(isPresented: Binding(get: { error != nil && snapshot == nil }, set: { if !$0 { error = nil } })) {
            if let error { Text(error).foregroundStyle(.red).textSelection(.enabled).padding().frame(maxWidth: 320) }
        }
        .dahliaModal {
            if let snapshot {
                ZStack {
                    DahliaModalBackdrop { if !isBusy { self.snapshot = nil } }
                    VStack(alignment: .leading, spacing: 16) {
                        ProjectEditorSheetHeader(
                            title: L10n.agentPackageExport,
                            isDisabled: isBusy,
                            onClose: { self.snapshot = nil },
                            closeShortcut: .cancelAction
                        )
                        Text(L10n.agentPackageExportHint).font(.dahliaSecondary)
                        AgentPackageContents(package: snapshot)
                        if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                        HStack {
                            Spacer()
                            Button(L10n.agentPackageExport) { save(snapshot) }.buttonStyle(.dahlia(.primary)).disabled(isBusy)
                        }
                    }
                    .padding(24).frame(width: 620).dahliaModalSurface()
                }
            }
        }
    }

    private func save(_ package: AgentPackage) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = package.definition.id + ".tar.gz"
        panel.allowedContentTypes = [.gzip]
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            isBusy = true
            Task {
                defer { isBusy = false }
                do { try await service.writeAgentPackage(package, to: url, replacingExisting: true)
                    snapshot = nil
                    error = nil
                } catch { self.error = error.localizedDescription }
            }
        }
    }
}
