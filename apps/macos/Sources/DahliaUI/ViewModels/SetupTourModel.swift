import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

@MainActor
@Observable
package final class SetupTourModel {
    package let mode: SetupTourMode
    package let originalWorkspace: WorkspaceRecord?

    package private(set) var currentStep: SetupTourStep
    package private(set) var isCompleting = false
    /// A tour that starts from the beginning checks for Pi before showing provider sign-in, which needs Pi itself.
    package private(set) var isCheckingPi: Bool
    package private(set) var needsPiSetup = false
    package private(set) var errorMessage: String?
    private let preferences: PreferencesAccess
    private let progressPreferences: PreferencesAccess?
    package private(set) var isPreparingWorkspace = false
    @ObservationIgnored private var preparationTask: Task<WorkspaceRecord?, Never>?
    private var preparationGeneration = 0

    package init(
        mode: SetupTourMode,
        currentWorkspace: WorkspaceRecord?,
        progressDefaults: UserDefaults? = nil,
        preferences: PreferencesAccess = PreferencesAccess()
    ) {
        self.mode = mode
        self.preferences = preferences
        originalWorkspace = currentWorkspace
        let progressPreferences = progressDefaults.map { PreferencesAccess(defaults: $0) }
        self.progressPreferences = progressPreferences
        currentStep = .modelProvider
        isCheckingPi = true

        if mode == .initial, currentWorkspace == nil, let progressPreferences,
           let restoredStep = SetupTourPresentationPolicy.restoredStep(in: progressPreferences) {
            isCheckingPi = false
            needsPiSetup = restoredStep == .pi
            // An earlier release asked for model providers later, so its unfinished tour has not reached them yet.
            let skippedModelProvider = SetupTourPresentationPolicy.hasProgressBeforeModelProviderMoved(in: progressPreferences)
                && [.workingLanguages, .permissions].contains(restoredStep)
            currentStep = skippedModelProvider ? .modelProvider : restoredStep
        }
    }

    package var canGoBack: Bool {
        currentStep != visibleSteps.first && !isCompleting && !isCheckingPi
    }

    package var canContinue: Bool {
        !isCompleting && !isCheckingPi
    }

    package var canDismiss: Bool {
        mode == .manual && !isCompleting
    }

    package var visibleSteps: [SetupTourStep] {
        SetupTourStep.allCases.filter { $0 != .pi || needsPiSetup }
    }

    /// Offers Pi's installation first when it is missing. A cancelled check runs again when the tour reappears.
    package func checkPi(
        isPiAvailable: (() async -> Bool)? = nil
    ) async {
        guard isCheckingPi else { return }
        let available: Bool
        if let isPiAvailable {
            available = await isPiAvailable()
        } else {
            let preferences = preferences
            available = await PiBundle.isAvailable(preferences: preferences)
        }
        guard !Task.isCancelled else { return }
        isCheckingPi = false
        needsPiSetup = !available
        // Nothing can move the tour while it checks, so it is still at its first step.
        if needsPiSetup {
            currentStep = .pi
            persistProgress()
        }
    }

    package func prepareInitialWorkspace(
        resolve: @escaping @MainActor () async -> WorkspaceRecord?
    ) async -> WorkspaceRecord? {
        guard mode == .initial else { return nil }
        // Creating Default must not make an unfinished tour disappear on the next launch.
        persistProgress()
        let task: Task<WorkspaceRecord?, Never>
        if let preparationTask {
            task = preparationTask
        } else {
            preparationGeneration += 1
            task = Task { await resolve() }
            preparationTask = task
            isPreparingWorkspace = true
        }
        let generation = preparationGeneration
        let workspace = await task.value
        guard generation == preparationGeneration else { return nil }
        preparationTask = nil
        isPreparingWorkspace = false
        return workspace
    }

    package var keepsOriginalWorkspace: Bool {
        originalWorkspace != nil
    }

    package func advance() {
        guard canContinue,
              let currentIndex = visibleSteps.firstIndex(of: currentStep),
              visibleSteps.indices.contains(currentIndex + 1) else { return }
        currentStep = visibleSteps[currentIndex + 1]
        errorMessage = nil
        persistProgress()
    }

    package func goBack() {
        guard canGoBack,
              let currentIndex = visibleSteps.firstIndex(of: currentStep),
              visibleSteps.indices.contains(currentIndex - 1) else { return }
        currentStep = visibleSteps[currentIndex - 1]
        errorMessage = nil
        persistProgress()
    }

    package func beginCompletion() {
        isCompleting = true
        errorMessage = nil
    }

    package func finishCompletion(errorMessage: String?) {
        isCompleting = false
        self.errorMessage = errorMessage
    }

    package func returnToStep(_ step: SetupTourStep) {
        guard let stepIndex = visibleSteps.firstIndex(of: step),
              let currentIndex = visibleSteps.firstIndex(of: currentStep),
              stepIndex < currentIndex,
              !isCompleting else { return }
        currentStep = step
        errorMessage = nil
        persistProgress()
    }

    private func persistProgress() {
        guard mode == .initial, let progressPreferences else { return }
        SetupTourPresentationPolicy.saveProgress(step: currentStep, in: progressPreferences)
    }
}
