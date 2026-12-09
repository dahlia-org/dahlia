import DahliaAI
import DahliaFoundation
import DahliaProviderAccounts
import SwiftUI

/// The model providers of Settings > Providers > Add Provider, filtered to models: the Pi subscriptions and
/// Databricks. Signing out and removing stay in Settings.
package struct ModelProviderSetupStepView: View {
    @State private var controllers: [PiSubscriptionController]
    @State private var mcp: AgentMCPSettingsModel
    /// The list needs a Google registration even though the models filter hides Google.
    @State private var google: GoogleProviderAccountController

    package init(googleAccounts: GoogleProviderAccountsModel, oauth: DatabricksOAuthService, runtime: PiRuntimeService) {
        _controllers = State(initialValue: PiSubscription.allCases.map { PiSubscriptionController(subscription: $0, service: runtime) })
        _mcp = State(initialValue: AgentMCPSettingsModel(service: runtime, oauth: oauth))
        _google = State(initialValue: googleAccounts.registrationController())
    }

    package var body: some View {
        AgentProviderRegistrationView(
            model: mcp,
            subscriptions: controllers,
            google: google,
            capability: .models,
            isEmbedded: true,
            onClose: {}
        )
        .frame(maxWidth: 520)
        .task {
            await withTaskGroup { group in
                for controller in controllers {
                    group.addTask { await controller.activate() }
                }
            }
        }
        // A sign-in made elsewhere (another settings window) updates the rows too.
        .onReceive(AppNotifications.publisher(PiModelsChanged.self)) { _ in
            for controller in controllers where !controller.isBusy {
                Task { await controller.activate() }
            }
        }
    }
}
