import AppKit
import DahliaFoundation
import SwiftUI
import UniformTypeIdentifiers

struct AgentPackageImportButton: View {
    let model: AgentsModel
    var body: some View {
        Button {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = true
            panel.allowsMultipleSelection = false
            panel.allowedContentTypes = [.gzip, .folder]
            panel.begin { result in
                guard result == .OK, let url = panel.url else { return }
                Task { await model.importPackage(url) }
            }
        } label: {
            Label(L10n.agentPackageImport, systemImage: "square.and.arrow.down").padding(.vertical, 3)
        }
        .buttonStyle(.dahlia(.secondary))
        .disabled(model.isBusy)
    }
}
