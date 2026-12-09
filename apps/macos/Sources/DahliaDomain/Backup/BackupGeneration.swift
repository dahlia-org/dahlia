import DahliaFoundation
import Foundation

package struct BackupMetadata: Codable, Equatable, Sendable {
    package static let currentFormatVersion = 5

    package enum Reason: String, Codable, Sendable {
        case manual
        case beforeRestore
    }

    package let formatVersion: Int
    package let generationId: UUID
    package let createdAt: Date
    package let schemaVersion: Int
    package let migrationIdentifier: String
    package let appVersion: String
    package let appBuild: String
    package let reason: Reason
    package let workspaces: [BackupWorkspace]

    package init(
        formatVersion: Int,
        generationId: UUID,
        createdAt: Date,
        schemaVersion: Int,
        migrationIdentifier: String,
        appVersion: String,
        appBuild: String,
        reason: Reason,
        workspaces: [BackupWorkspace]
    ) {
        self.formatVersion = formatVersion
        self.generationId = generationId
        self.createdAt = createdAt
        self.schemaVersion = schemaVersion
        self.migrationIdentifier = migrationIdentifier
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.reason = reason
        self.workspaces = workspaces
    }
}

package struct BackupWorkspace: Codable, Equatable, Sendable, Identifiable {
    package let id: UUID
    package let name: String

    package init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }
}

package struct BackupGeneration: Identifiable, Equatable, Sendable {
    package var id: URL { fileURL }

    package let fileURL: URL
    package let metadata: BackupMetadata?
    package let fileSize: Int64
    package let validationError: String?

    package var isValid: Bool {
        metadata != nil && validationError == nil
    }

    package init(fileURL: URL, metadata: BackupMetadata? = nil, fileSize: Int64, validationError: String? = nil) {
        self.fileURL = fileURL
        self.metadata = metadata
        self.fileSize = fileSize
        self.validationError = validationError
    }
}

package struct BackupPreflightItem: Identifiable, Equatable, Sendable {
    package enum State: String, Sendable {
        case recording
        case awaitingConfirmation
        case processing
        case interrupted
        case failed
    }

    package var id: UUID { sessionId }

    package let sessionId: UUID
    package let meetingId: UUID
    package let workspaceId: UUID
    package let meetingName: String
    package let startedAt: Date
    package let state: State
    package let failureMessage: String?
    package let canTranscribe: Bool

    package var canStartTranscription: Bool {
        guard canTranscribe else { return false }
        return switch state {
        case .awaitingConfirmation, .interrupted, .failed:
            true
        case .recording, .processing:
            false
        }
    }

    package var isWorkInProgress: Bool {
        state == .recording || state == .processing
    }

    package var canDiscard: Bool {
        !isWorkInProgress
    }

    package var hasUnavailableAudio: Bool {
        !canTranscribe && canDiscard
    }

    package var statusDescription: String {
        if hasUnavailableAudio { return L10n.batchRecordingAudioUnavailable }
        return switch state {
        case .recording: L10n.recordingInProgress
        case .awaitingConfirmation: L10n.awaitingTranscription
        case .processing: L10n.transcriptionInProgress
        case .interrupted: L10n.batchTranscriptionInterrupted
        case .failed: failureMessage ?? L10n.transcriptionFailed
        }
    }

    package init(
        sessionId: UUID,
        meetingId: UUID,
        workspaceId: UUID,
        meetingName: String,
        startedAt: Date,
        state: State,
        failureMessage: String? = nil,
        canTranscribe: Bool
    ) {
        self.sessionId = sessionId
        self.meetingId = meetingId
        self.workspaceId = workspaceId
        self.meetingName = meetingName
        self.startedAt = startedAt
        self.state = state
        self.failureMessage = failureMessage
        self.canTranscribe = canTranscribe
    }
}

package struct WorkspaceBackupRestoreRequest: Codable, Equatable, Sendable {
    package enum Mode: String, Codable, Sendable {
        case overwrite
        case newWorkspace
    }

    package let sourceWorkspaceId: UUID
    package let targetWorkspaceId: UUID
    package let mode: Mode
    package let name: String

    package init(sourceWorkspaceId: UUID, targetWorkspaceId: UUID, mode: Mode, name: String) {
        self.sourceWorkspaceId = sourceWorkspaceId
        self.targetWorkspaceId = targetWorkspaceId
        self.mode = mode
        self.name = name
    }
}
