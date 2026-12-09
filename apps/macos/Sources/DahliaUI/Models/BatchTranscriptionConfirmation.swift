import DahliaCapture
import DahliaFoundation
import DahliaRecordingWorkflow
import Foundation

package struct BatchTranscriptionProjectSelection: Equatable {
    package let projects: [FlatProjectRow]
    package let selectedProjectId: UUID?
    package let errorMessage: String?

    package static let unavailable = Self(
        projects: [],
        selectedProjectId: nil,
        errorMessage: nil
    )

    package init(projects: [FlatProjectRow], selectedProjectId: UUID? = nil, errorMessage: String? = nil) {
        self.projects = projects
        self.selectedProjectId = selectedProjectId
        self.errorMessage = errorMessage
    }
}

package struct BatchTranscriptionConfirmation: Identifiable, Equatable {
    package enum Purpose: Equatable {
        case initialOrRetry
        case retranscription(sessionIds: [UUID])
    }

    package let sessionId: UUID
    package let meetingId: UUID
    package let suggestedLocaleIdentifier: String
    package let initialLanguageSelection: BatchTranscriptionLanguageSelection
    package let allowsRecordedLanguageSelection: Bool
    package let automaticLanguageCandidateSnapshot: BatchLanguageDetectionCandidateSnapshot?
    package let purpose: Purpose
    package let processingMethod: RecordingProcessingMethod?
    package let processingJobID: UUID?
    package let initiallyGeneratesSummary: Bool
    package let summaryGenerationOptions: SummaryGenerationOptions
    package let projectSelection: BatchTranscriptionProjectSelection

    package init(
        sessionId: UUID,
        meetingId: UUID,
        suggestedLocaleIdentifier: String,
        initialLanguageSelection: BatchTranscriptionLanguageSelection? = nil,
        allowsRecordedLanguageSelection: Bool? = nil,
        automaticLanguageCandidateSnapshot: BatchLanguageDetectionCandidateSnapshot? = nil,
        purpose: Purpose = .initialOrRetry,
        initiallyGeneratesSummary: Bool = false,
        processingMethod: RecordingProcessingMethod? = nil,
        processingJobID: UUID? = nil,
        summaryGenerationOptions: SummaryGenerationOptions = .manual,
        projectSelection: BatchTranscriptionProjectSelection = .unavailable
    ) {
        if case let .retranscription(sessionIds) = purpose {
            precondition(!sessionIds.isEmpty && sessionIds.contains(sessionId))
        }
        self.sessionId = sessionId
        self.meetingId = meetingId
        self.suggestedLocaleIdentifier = suggestedLocaleIdentifier
        let resolvedLanguageSelection = initialLanguageSelection
            ?? .manual(localeIdentifier: suggestedLocaleIdentifier)
        self.initialLanguageSelection = resolvedLanguageSelection
        self.allowsRecordedLanguageSelection = allowsRecordedLanguageSelection
            ?? (resolvedLanguageSelection == .recorded)
        self.automaticLanguageCandidateSnapshot = automaticLanguageCandidateSnapshot
        self.purpose = purpose
        self.processingMethod = processingMethod
        self.processingJobID = processingJobID
        self.initiallyGeneratesSummary = processingMethod != nil || initiallyGeneratesSummary
        self.summaryGenerationOptions = summaryGenerationOptions
        self.projectSelection = projectSelection
    }

    package var id: UUID { sessionId }

    package var isRetranscription: Bool {
        if case .retranscription = purpose { true } else { false }
    }
}
