import DahliaDomain
import DahliaFoundation
import SwiftUI

private struct SummaryGenerationConfirmationPresentationModifier: ViewModifier {
    @Environment(PiApplicationServices.self) private var pi
    @Environment(AppSettings.self) private var settings
    @State private var isGenerating = false
    @Binding var isPresented: Bool
    @Bindable var viewModel: RecordingStore
    package var sidebarViewModel: SidebarViewModel

    package func body(content: Content) -> some View {
        ZStack {
            content
                .disabled(isPresented)
                .accessibilityHidden(isPresented)

            if isPresented {
                DahliaModalBackdrop(action: dismiss)

                SummaryGenerationConfirmationView(
                    runtime: pi.runtime,
                    title: isBulk ? L10n.regenerateSelectedSummariesConfirmationTitle : L10n.summaryGenerationConfirmationTitle,
                    description: isBulk
                        ? L10n.regenerateSelectedSummariesConfirmationDescription
                        : L10n.summaryGenerationConfirmationDescription,
                    actionTitle: isBulk ? L10n.regenerateSummaries : L10n.generateSummary,
                    projects: isBulk ? nil : sidebarViewModel.flatProjects,
                    initialProjectId: isBulk ? nil : viewModel.details.currentProjectId,
                    initialDetailLevel: settings.summaryDetailLevel,
                    loadSourceAvailability: loadSourceAvailability,
                    onCancel: dismiss,
                    onGenerate: generate
                )
                .dahliaModalSurface()
            }
        }
        .transition(.identity)
    }

    private var isBulk: Bool { sidebarViewModel.selectedMeetingIds.count > 1 }

    private var meetingIDs: Set<UUID> {
        if isBulk { return sidebarViewModel.selectedMeetingIds }
        return viewModel.details.currentMeetingId.map { [$0] } ?? []
    }

    private func loadSourceAvailability() async throws -> SummaryGenerationSourceAvailability {
        try await viewModel.summaries.summaryGenerationSourceAvailability(
            meetingIDs: meetingIDs,
            dbQueue: isBulk ? sidebarViewModel.dbQueue : nil
        )
    }

    private func generate(options: SummaryGenerationOptions, projectID: UUID?) async -> String? {
        guard !isGenerating else { return nil }
        isGenerating = true
        defer { isGenerating = false }
        if isBulk {
            viewModel.summaries.triggerManualSummaries(
                meetingIds: meetingIDs,
                dbQueue: sidebarViewModel.dbQueue,
                workspaceURL: sidebarViewModel.currentWorkspace?.url,
                options: options
            )
            return nil
        }
        if let error = await viewModel.details.assignCurrentMeetingProject(projectID) { return error }
        guard !viewModel.summaries.triggerManualSummary(options: options) else { return nil }
        return viewModel.summaries.isSummaryGenerating ? nil : L10n.summaryGenerationFailed
    }

    private func dismiss() {
        guard !isGenerating else { return }
        isPresented = false
    }
}

package extension View {
    func summaryGenerationConfirmationPresentation(
        isPresented: Binding<Bool>,
        viewModel: RecordingStore,
        sidebarViewModel: SidebarViewModel
    ) -> some View {
        modifier(SummaryGenerationConfirmationPresentationModifier(
            isPresented: isPresented,
            viewModel: viewModel,
            sidebarViewModel: sidebarViewModel
        ))
    }
}
