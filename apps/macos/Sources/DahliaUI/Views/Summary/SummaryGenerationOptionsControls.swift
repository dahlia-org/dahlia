import DahliaFoundation
import SwiftUI

package struct SummaryGenerationOptionsControls: View {
    @Binding var detailLevel: SummaryDetailLevel?
    @Binding var exportsToWorkspace: Bool
    package let isEnabled: Bool

    package var body: some View {
        Picker(selection: $detailLevel) {
            Text(L10n.workspaceGenerationDefault).font(.dahliaBody).tag(SummaryDetailLevel?.none)
            ForEach(SummaryDetailLevel.allCases) { level in
                Text(level.displayName).font(.dahliaBody).tag(Optional(level))
            }
        } label: {
            Text(L10n.summaryDetailLevel)
            Text(L10n.summaryDetailLevelDescription)
        }
        .pickerStyle(.menu)
        .disabled(!isEnabled)

        Toggle(isOn: $exportsToWorkspace) {
            Text(L10n.exportBatchSummaryToWorkspace)
            Text(L10n.exportBatchSummaryToWorkspaceDescription)
        }
        .toggleStyle(.dahliaCheckbox)
        .disabled(!isEnabled)
    }

}
