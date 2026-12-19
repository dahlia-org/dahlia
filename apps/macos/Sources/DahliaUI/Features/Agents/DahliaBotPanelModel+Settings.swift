import AppKit
import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension DahliaBotPanelModel {
    func setIntakeModel(_ selected: String) {
        guard areSettingsLoaded else { return }
        intakeModel = selected
        intakeEffort = effort(intakeEffort, for: selected)
        saveModel(.intake)
    }

    func setUnattendedModel(_ selected: String) {
        guard areSettingsLoaded else { return }
        unattendedModel = selected
        unattendedEffort = effort(unattendedEffort, for: selected)
        saveModel(.unattended)
    }

    func setIntakeEffort(_ effort: String) {
        guard areSettingsLoaded else { return }
        intakeEffort = effort
        saveModel(.intake)
    }

    func setUnattendedEffort(_ effort: String) {
        guard areSettingsLoaded else { return }
        unattendedEffort = effort
        saveModel(.unattended)
    }

    func setSmartRouting(_ enabled: Bool) {
        guard areSettingsLoaded, let agentID else { return }
        smartRouting = enabled
        saveSetting(for: agentID) { [saveSmartRouting] in try await saveSmartRouting(agentID, enabled) }
    }

    func setWorkerApprovalMethod(_ method: ChatApprovalMethod) {
        guard areSettingsLoaded, let agentID else { return }
        workerApprovalMethod = method
        saveSetting(for: agentID) { [saveWorkerApprovalMethod] in try await saveWorkerApprovalMethod(agentID, method) }
    }

    func setWorkerDeniedTools(_ denied: [String]) {
        guard areSettingsLoaded, let agentID else { return }
        setWorkerDeniedTools(denied, for: agentID)
    }

    /// A departing editor still saves to its original agent after navigation changes the selection.
    func setWorkerDeniedTools(_ denied: [String], for agentID: String) {
        if self.agentID == agentID { workerDeniedTools = denied }
        saveSetting(for: agentID) { [saveWorkerDeniedTools] in try await saveWorkerDeniedTools(agentID, denied) }
    }

    private func saveModel(_ use: AgentSettings.ModelUse) {
        guard let agentID else { return }
        let (model, effort) = switch use {
        case .intake: (intakeModel, intakeEffort)
        case .unattended: (unattendedModel, unattendedEffort)
        }
        let expected = modelSettings.modelChoice(for: use)
        let choice = AgentSettings.ModelChoice(model: model, effort: effort)
        modelSettings.setModelChoice(choice, for: use)
        saveSetting(for: agentID) { [saveAgentModel] in try await saveAgentModel(agentID, use, choice, expected) }
    }

    private func saveSetting(for agentID: String, _ save: @escaping @Sendable () async throws -> Void) {
        // Persistence outlives the editor; its pending state and errors belong only to the matching selection.
        let generation = self.agentID == agentID ? agentGeneration : nil
        if generation != nil {
            settingsRevision += 1
            pendingSettingsSaves += 1
        }
        Task {
            var failure: (any Error)?
            do { try await save() } catch { failure = error }
            guard generation == agentGeneration else { return }
            pendingSettingsSaves -= 1
            if let failure {
                self.error = failure.localizedDescription
                if failure is AgentSettingsConflict { try? await refreshSettings() }
            }
        }
    }

    /// A periodic read must not replace a choice edited while it was awaiting the database.
    func refreshSettings() async throws {
        guard let agentID, pendingSettingsSaves == 0 else { return }
        let generation = agentGeneration
        let revision = settingsRevision
        let agent = try await loadAgent(agentID)
        guard generation == agentGeneration, revision == settingsRevision else { return }
        modelSettings = agent.settings
        (intakeModel, intakeEffort) = (agent.settings.intakeModel ?? "", agent.settings.intakeEffort ?? "")
        (unattendedModel, unattendedEffort) = (agent.settings.unattendedModel ?? "", agent.settings.unattendedEffort ?? "")
        smartRouting = agent.settings.smartRouting
        workerApprovalMethod = agent.settings.workerApprovalMethod
        workerDeniedTools = agent.settings.workerDeniedTools
        language = agent.settings.language ?? ""
        areSettingsLoaded = true
    }

    internal func effort(_ current: String, for selected: String) -> String {
        guard let chosen = models.first(where: { $0.model == selected }) else { return selected.isEmpty ? "" : current }
        return chosen.supportedReasoningEfforts.contains { $0.reasoningEffort == current } ? current : chosen.defaultReasoningEffort
    }

    func editSoul() {
        guard !isSavingSoul else { return }
        soulDraft = soul
    }

    func saveSoul() async {
        guard !isSavingSoul, let text = soulDraft, let agentID else { return }
        let generation = agentGeneration
        isSavingSoul = true
        defer { if generation == agentGeneration { isSavingSoul = false } }
        do {
            try await saveSoulFile(agentID, text)
            guard generation == agentGeneration else { return }
            soul = text
            soulDraft = nil
        } catch {
            guard generation == agentGeneration else { return }
            self.error = error.localizedDescription
        }
    }

    func setLanguage(_ language: String) {
        guard areSettingsLoaded, let agentID else { return }
        self.language = language
        saveSetting(for: agentID) { [saveLanguage] in try await saveLanguage(agentID, language.nilIfBlank) }
    }

    func showSoulInFinder() async {
        guard let agentID, let url = try? await service.orchestrator.botSoulURL(agentID) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

}
