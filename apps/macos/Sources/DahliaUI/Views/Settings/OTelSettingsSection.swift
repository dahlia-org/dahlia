import DahliaFoundation
import DahliaProviderAccounts
import SwiftUI

/// Where the OTel collector sends Pi's traces, metrics and logs and the app's own logs and metrics, and how that went.
package struct OTelSettingsSection: View {
    @Environment(OTelSettingsModel.self) private var model
    @Environment(WorkspaceAISettingsModel.self) private var workspaceSettings
    @Environment(MainWindowNavigation.self) private var navigation

    package var body: some View {
        Section {
            Picker(L10n.tracingDestination, selection: Binding(get: { model.selection?.connectionID }, set: { id in
                Task { await model.select(model.options.first { $0.id == id }?.account) }
            })) {
                Text(L10n.tracingDestinationNone).font(.dahliaBody).tag(UUID?.none)
                ForEach(model.options) { option in
                    Text(option.name).font(.dahliaBody).tag(Optional(option.id))
                }
            }
            if model.selection != nil {
                ForEach(OTelContent.allCases, id: \.self) { item in
                    Toggle(isOn: Binding(get: { model.content.contains(item) }, set: { model.setContent(item, isOn: $0) })) {
                        Text(item.title)
                        Text(item.detail)
                    }
                    .toggleStyle(.dahliaSwitch)
                }
            }
            if model.selection != nil { statusRows }
        } footer: {
            Text(L10n.tracingDescription)
        }
        .task { model.requestRefresh() }
        .task { await model.watchStatus() }
    }

    @ViewBuilder
    private var statusRows: some View {
        let status = model.status
        if status.isPreparing {
            LabeledContent(L10n.tracingStatus) { ProgressView().controlSize(.small) }
        } else if let error = status.error {
            LabeledContent(L10n.tracingStatus) {
                HStack {
                    if status.needsCatalogSchema,
                       let id = model.selection?.databricksConnectionID,
                       let connection = workspaceSettings.databricksConnections.first(where: { $0.id == id }) {
                        Button(L10n.databricksCatalogSchemaEdit) {
                            navigation.editDatabricksCatalogSchema(
                                for: connection,
                                oauth: workspaceSettings.databricksService,
                                repository: try? workspaceSettings.providerAccounts.settingsStore()
                            )
                        }
                        .buttonStyle(.dahlia())
                    }
                    Button(L10n.retry) { Task { await model.retry() } }
                        .buttonStyle(.dahlia())
                }
            }
            SettingsStatusMessage(text: error, systemImage: "exclamationmark.triangle", tint: .orange)
        } else {
            if let summary = status.summary {
                LabeledContent(L10n.tracingTables) {
                    Text(summary).foregroundStyle(.secondary).textSelection(.enabled).multilineTextAlignment(.trailing)
                }
            }
            ForEach(OTLPSignal.allCases, id: \.self) { signal in
                LabeledContent(signal.title) {
                    Text(Self.describe(status.signals[signal])).foregroundStyle(.secondary)
                }
            }
        }
    }

    private static func describe(_ status: OTelSignalStatus?) -> String {
        guard let status else { return L10n.tracingNothingSent }
        let state = status.lastFailure ?? status.lastSuccess.map { L10n.tracingLastSent($0.formatted(date: .omitted, time: .standard)) }
            ?? L10n.tracingNothingSent
        return status.dropped > 0 ? "\(state) · \(L10n.tracingDropped(status.dropped))" : state
    }
}

package extension OTelContent {
    var title: String {
        switch self {
        case .userPrompts: L10n.tracingUserPrompts
        case .assistantResponses: L10n.tracingAssistantResponses
        case .toolDetails: L10n.tracingToolDetails
        case .toolContent: L10n.tracingToolContent
        }
    }

    var detail: String {
        switch self {
        case .userPrompts: L10n.tracingUserPromptsDetail
        case .assistantResponses: L10n.tracingAssistantResponsesDetail
        case .toolDetails: L10n.tracingToolDetailsDetail
        case .toolContent: L10n.tracingToolContentDetail
        }
    }
}

package extension OTLPSignal {
    var title: String {
        switch self {
        case .traces: L10n.tracingTraces
        case .logs: L10n.tracingLogs
        case .metrics: L10n.tracingMetrics
        }
    }
}
