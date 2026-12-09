import AppKit
import DahliaFoundation
import SwiftUI

/// External destinations for the selected meeting's generated summary.
package struct SummaryOpenMenu: View {
    @Bindable var viewModel: RecordingStore

    package var body: some View {
        Menu(L10n.openSummary, systemImage: "arrow.up.forward.app") {
            Button(L10n.openInObsidian, systemImage: "book.closed", action: openInObsidian)
                .disabled(viewModel.summaries.lastSummaryURL == nil || !ObsidianLauncher.isInstalled)

            Button(L10n.openInBrowser, systemImage: "globe", action: openInBrowser)
                .disabled(viewModel.summaries.currentSummaryGoogleFileURL == nil)
        }
    }

    private func openInObsidian() {
        guard let summaryURL = viewModel.summaries.lastSummaryURL else { return }
        ObsidianLauncher.open(summaryURL)
    }

    private func openInBrowser() {
        guard let browserURL = viewModel.summaries.currentSummaryGoogleFileURL else { return }
        NSWorkspace.shared.open(browserURL)
    }
}
