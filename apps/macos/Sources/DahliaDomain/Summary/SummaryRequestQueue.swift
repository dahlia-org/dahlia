import DahliaFoundation
import Foundation

/// Owns pending input groups and admission decisions; progress views are projections of this state.
@MainActor
package final class SummaryRequestQueue {
    package final class Pending {
        package let meetingId: UUID
        package fileprivate(set) var options: SummaryGenerationOptions
        package let dbQueue: any WriteDatabase
        package let workspaceURL: URL?
        package let jobID: UUID
        package let recordingSessionID: UUID?
        package let generationSettings: SummaryGenerationSettings
        package fileprivate(set) var sessionIDs: Set<UUID>
        package fileprivate(set) var completedSessionIDs: Set<UUID> = []
        package fileprivate(set) var allowsCoalescing = true
        package fileprivate(set) var transcriptionProgressBySessionID: [UUID: Double] = [:]
        package fileprivate(set) var hasFailure = false

        package init(
            sessionID: UUID,
            meetingId: UUID,
            options: SummaryGenerationOptions,
            dbQueue: any WriteDatabase,
            workspaceURL: URL?,
            jobID: UUID,
            recordingSessionID: UUID?,
            generationSettings: SummaryGenerationSettings
        ) {
            self.meetingId = meetingId
            self.options = options
            self.dbQueue = dbQueue
            self.workspaceURL = workspaceURL
            self.jobID = jobID
            self.recordingSessionID = recordingSessionID
            self.generationSettings = generationSettings
            sessionIDs = [sessionID]
        }

        package var isTranscriptionCompleted: Bool { sessionIDs.isSubset(of: completedSessionIDs) }
        package var transcriptionProgress: Double {
            guard !sessionIDs.isEmpty else { return 0 }
            return sessionIDs.reduce(0.0) { $0 + (transcriptionProgressBySessionID[$1] ?? 0) } / Double(sessionIDs.count)
        }

        fileprivate var sortKey: String { sessionIDs.map(\.uuidString).min() ?? "" }
        fileprivate func matches(database: any WriteDatabase, workspaceURL: URL?) -> Bool {
            dbQueue.identity == database.identity && self.workspaceURL?.standardizedFileURL == workspaceURL?.standardizedFileURL
        }
    }

    package struct Preceding {
        let database: any WriteDatabase
        let workspaceURL: URL?
        let options: SummaryGenerationOptions

        package init(database: any WriteDatabase, workspaceURL: URL?, options: SummaryGenerationOptions) {
            self.database = database
            self.workspaceURL = workspaceURL
            self.options = options
        }
    }

    package struct Ready {
        package let first: Pending
        package let options: SummaryGenerationOptions
        package let redundantJobIDs: Set<UUID>
    }

    private var bySessionID: [UUID: Pending] = [:]
    private var activeJobs: [UUID: Set<UUID>] = [:]

    package init() {}

    package subscript(sessionID: UUID) -> Pending? { bySessionID[sessionID] }
    package var pendingSessionCount: Int { bySessionID.count }
    package var completedSessionCount: Int { Set(bySessionID.values.flatMap(\.completedSessionIDs)).count }
    package var pendingMeetingIDs: Set<UUID> { Set(bySessionID.values.map(\.meetingId)) }
    package var activeMeetingIDs: Set<UUID> { Set(activeJobs.keys) }
    package var pendingRequests: [Pending] {
        var seen: Set<UUID> = []
        return bySessionID.values.filter { seen.insert($0.jobID).inserted }
    }

    package func insert(_ request: Pending, sessionIDs: Set<UUID>? = nil, completedSessionIDs: Set<UUID> = [], allowsCoalescing: Bool = true) {
        if let sessionIDs { request.sessionIDs = sessionIDs }
        request.completedSessionIDs = completedSessionIDs
        request.allowsCoalescing = allowsCoalescing
        for sessionID in request.sessionIDs {
            bySessionID[sessionID] = request
        }
    }

    package func registerSessions(anchorSessionID: UUID, meetingID: UUID, sessionIDs: Set<UUID>) -> Pending? {
        guard let request = bySessionID[anchorSessionID], request.meetingId == meetingID else { return nil }
        remove(request)
        request.sessionIDs = sessionIDs
        request.completedSessionIDs.formIntersection(sessionIDs)
        request.transcriptionProgressBySessionID = request.transcriptionProgressBySessionID.filter { sessionIDs.contains($0.key) }
        for sessionID in sessionIDs {
            bySessionID[sessionID] = request
        }
        return request
    }

    package func remove(_ request: Pending) {
        for sessionID in request.sessionIDs where bySessionID[sessionID] === request {
            bySessionID[sessionID] = nil
        }
    }

    package func remove(jobID: UUID) {
        for request in pendingRequests where request.jobID == jobID {
            remove(request)
        }
    }

    package func markStarted(meetingID: UUID, jobID: UUID) { activeJobs[meetingID, default: []].insert(jobID) }
    package func markFinished(meetingID: UUID, jobID: UUID) {
        activeJobs[meetingID]?.remove(jobID)
        if activeJobs[meetingID]?.isEmpty == true { activeJobs[meetingID] = nil }
    }

    package func markFailed(jobID: UUID) {
        for request in pendingRequests where request.jobID == jobID {
            request.hasFailure = true
        }
    }

    @discardableResult
    package func update(_ update: BatchTranscriptionUpdate) -> Pending? {
        let sessionID = update.state.sessionId
        guard let request = bySessionID[sessionID], request.meetingId == update.meetingId, !request.hasFailure else { return nil }
        let progress: Double
        switch update.state {
        case .recording, .awaitingConfirmation, .queued: progress = 0
        case let .running(_, batchProgress):
            progress = batchProgress.map { $0.totalFileCount > 0 ? min(Double($0.completedFileCount) / Double($0.totalFileCount), 1) : 0 } ?? 0
        case .completed:
            request.completedSessionIDs.insert(sessionID)
            progress = 1
        case .interrupted, .failed, .retranscriptionFailed:
            request.hasFailure = true
            return request
        }
        request.transcriptionProgressBySessionID[sessionID] = progress
        return request
    }

    package func takeReady(meetingID: UUID, blocked: Bool, preceding: Preceding? = nil) -> Ready? {
        let candidates = pendingRequests.filter { $0.meetingId == meetingID && !$0.hasFailure }
        if let preceding {
            for request in candidates where request.recordingSessionID == nil && request.allowsCoalescing
                && request.matches(database: preceding.database, workspaceURL: preceding.workspaceURL) {
                request.options = .merging([request.options, preceding.options])
            }
        }
        guard !blocked, activeJobs[meetingID] == nil else { return nil }
        let completed = candidates.filter(\.isTranscriptionCompleted).sorted { $0.sortKey < $1.sortKey }
        let first = preceding.flatMap { prior in
            completed.first { $0.matches(database: prior.database, workspaceURL: prior.workspaceURL) }
        } ?? completed.first
        guard let first else { return nil }
        let group = completed.filter {
            $0 === first || ($0.allowsCoalescing && first.allowsCoalescing
                && $0.recordingSessionID == nil && first.recordingSessionID == nil
                && $0.matches(database: first.dbQueue, workspaceURL: first.workspaceURL))
        }
        for request in group {
            remove(request)
        }
        return Ready(first: first, options: .merging(group.map(\.options)), redundantJobIDs: Set(group.map(\.jobID)).subtracting([first.jobID]))
    }
}
