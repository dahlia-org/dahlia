import DahliaDomain
import DahliaFoundation
import SwiftUI

/// Adds a Unity Gateway MCP service by its fully qualified Unity Catalog name.
package struct AgentMCPRegistrationView: View {
    package let model: AgentMCPSettingsModel
    package let provider: AgentMCPProvider
    @State private var serviceName = ""
    @State private var errorMessage: String?
    @FocusState private var isFocused: Bool
    package let onClose: () -> Void
    /// The service would take another server's name; the caller asks how to register it.
    package let onConflict: (_ service: String, _ existing: AgentMCPServer) -> Void

    package var body: some View {
        ZStack {
            DahliaModalBackdrop(action: onClose)

            VStack(alignment: .leading, spacing: 16) {
                Text(L10n.mcpAddService)
                    .font(.dahliaTitle2)
                    .accessibilityAddTraits(.isHeader)
                Text(L10n.unityGatewayHost(provider.host))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextField(L10n.mcpServiceName, text: $serviceName, prompt: Text("main.default.notion"))
                    .textFieldStyle(.roundedBorder)
                    .focused($isFocused)
                    .onSubmit(add)
                Text(L10n.mcpServiceNameHelp).foregroundStyle(.secondary)
                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                HStack {
                    Spacer()
                    Button(L10n.cancel, action: onClose)
                        .buttonStyle(.dahlia())
                        .keyboardShortcut(.cancelAction)
                    Button(L10n.add, action: add)
                        .buttonStyle(.dahlia(.primary))
                        .keyboardShortcut(.defaultAction)
                        .disabled(serviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(24)
            .frame(width: 480)
            .dahliaModalSurface()
        }
        .transition(.identity)
        .onAppear { isFocused = true }
    }

    private func add() {
        do {
            let service = try AgentMCPSettingsModel.validatedServiceName(serviceName)
            if let existing = model.conflictingServer(for: service, of: provider) {
                return onConflict(service, existing)
            }
            try model.addService(service, to: provider)
            onClose()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

}
