import DahliaFoundation
import Foundation

public struct MeetingQuery: Sendable, Equatable {
    public var query: String?
    public var simple: Bool
    public var project: String?
    public var projectID: UUID?
    public var icalUID: String?
    public var attendee: String?
    public var createdFrom: Date?
    public var createdBefore: Date?
    public var limit: Int
    public var cursor: String?

    public init(
        query: String? = nil,
        simple: Bool = false,
        project: String? = nil,
        projectID: UUID? = nil,
        icalUID: String? = nil,
        attendee: String? = nil,
        createdFrom: Date? = nil,
        createdBefore: Date? = nil,
        limit: Int = 25,
        cursor: String? = nil
    ) {
        self.query = query
        self.simple = simple
        self.project = project
        self.projectID = projectID
        self.icalUID = icalUID
        self.attendee = attendee
        self.createdFrom = createdFrom
        self.createdBefore = createdBefore
        self.limit = limit
        self.cursor = cursor
    }
}

public struct MeetingQueryPage: Codable, Sendable, Equatable {
    public let workspace: ScopedWorkspace
    public let meetings: [MeetingMetadata]
    public let nextCursor: String?
    public var searchScope: String?
}

public struct ScreenshotTextQuery: Sendable, Equatable {
    /// nil は全文検索せず撮影順に一覧する。
    public var query: String?
    public var projectID: UUID?
    public var meetingID: UUID?
    public var fromElapsedSeconds: Double?
    public var toElapsedSeconds: Double?
    public var createdFrom: Date?
    public var createdBefore: Date?
    public var limit: Int
    public var cursor: String?

    public init(
        query: String? = nil,
        projectID: UUID? = nil,
        meetingID: UUID? = nil,
        fromElapsedSeconds: Double? = nil,
        toElapsedSeconds: Double? = nil,
        createdFrom: Date? = nil,
        createdBefore: Date? = nil,
        limit: Int = 20,
        cursor: String? = nil
    ) {
        self.query = query
        self.projectID = projectID
        self.meetingID = meetingID
        self.fromElapsedSeconds = fromElapsedSeconds
        self.toElapsedSeconds = toElapsedSeconds
        self.createdFrom = createdFrom
        self.createdBefore = createdBefore
        self.limit = limit
        self.cursor = cursor
    }
}

public struct ScreenshotTextQueryPage: Codable, Sendable, Equatable {
    public let workspace: ScopedWorkspace
    public let screenshots: [ScreenshotTextMetadata]
    public let nextCursor: String?
    public var searchScope: String?
}

public struct ScreenshotTextMetadata: Codable, Sendable, Equatable {
    public let id: UUID
    public let meetingID: UUID
    public let meetingName: String
    public let capturedAt: Date
    public let elapsedSeconds: Double
    public let timestamp: String
    public let mimeType: String
    /// 検索語の周辺、検索語がなければ先頭を短く切り出したもの。解析前は nil。
    public let detectedText: String?
    /// 解析前は nil。
    public let caption: String?
    public let filePath: String?
    /// 元画像に対する正規化クロップ座標 (`0...1`, 左上原点)。未設定または全面なら nil。
    public let cropRect: ScreenshotCropRect?
}

public struct ScopedWorkspace: Codable, Sendable, Equatable {
    public let id: UUID
    public let name: String
}

public struct MeetingMetadata: Codable, Sendable, Equatable {
    public let id: UUID
    public let name: String
    public let description: String
    public let project: String?
    public let projectID: UUID?
    public let icalUID: String?
    public let recurrenceID: String?
    public let calendarTitle: String?
    public let status: String
    public var isRecording = false
    public let durationSeconds: Double?
    public let createdAt: Date
    public let hasSummary: Bool
    public let transcriptSegmentCount: Int
    public let tags: [String]
}

public struct MeetingDetail: Codable, Sendable, Equatable {
    public let workspace: ScopedWorkspace
    public let meeting: MeetingMetadata
    /// 連携した Calendar 予定の参加者スナップショット。予定がなければ nil、人がいなければ空配列。
    public var attendees: [MeetingAttendee]?
    /// 読むための Markdown。`summary_format: structured` では返さない。
    public var summary: String?
    /// `update_meeting_summary` が受け取る構造化した要約。`summary_format: structured` のときだけ返す。
    public var structuredSummary: JSONValue?
    /// `update_meeting_summary` に渡す compare-and-swap 用の版。`structuredSummary` と組で返す。
    public var summaryVersion: String?
    public var textContent: TextContentAvailability?
}

public struct MeetingAttendee: Codable, Sendable, Equatable {
    public let email: String
    public let displayName: String?
}

public struct SummaryMutationResult: Codable, Sendable, Equatable {
    public enum WorkspaceExportOutcome: String, Codable, Sendable {
        /// Workspace の Markdown を新しい内容で書き直した。
        case updated
        /// 送られたドキュメントが保存済みと同一だったため、何も書かなかった。
        case unchanged
        /// この要約はまだ Workspace へ書き出されていないため、ファイルは作らなかった。
        case notExported = "not_exported"
        /// 書き出し記録はあるが実ファイルへ到達できなかったため、データベースだけ更新した。
        case fileMissing = "file_missing"
    }

    public let meetingID: UUID
    public let summaryVersion: String
    public let title: String
    public let description: String
    public let changed: Bool
    public let workspaceExport: WorkspaceExportOutcome
    /// 追従できず古いままになっている書き出し先。
    public let staleExports: [String]
}

public struct TranscriptPage: Codable, Sendable, Equatable {
    public var transcript: TranscriptInfo?
    public let workspace: ScopedWorkspace
    public let meetingID: UUID
    public let segments: [TranscriptEntry]
    public let nextCursor: String?
    public var nextAfter: String?
    public var textContent: TextContentAvailability?
}

public struct TranscriptEntry: Codable, Sendable, Equatable {
    public let id: UUID
    public let text: String
    public let speaker: String?
    public let startedAt: Date
    public let endedAt: Date?
    public let elapsedSeconds: Double
    public let endedElapsedSeconds: Double?
    public let timestamp: String
}

public struct ScreenshotList: Codable, Sendable, Equatable {
    package init(workspace: ScopedWorkspace?, screenshots: [MeetingScreenshotMetadata], errors: [ScreenshotIDError]) {
        self.workspace = workspace
        self.screenshots = screenshots
        self.errors = errors
    }

    /// ID がどの Workspace にも見つからなかったときは nil。
    public let workspace: ScopedWorkspace?
    public let screenshots: [MeetingScreenshotMetadata]
    /// 取得できなかった ID。他の ID の取得は止めない。
    public let errors: [ScreenshotIDError]
}

public struct ScreenshotIDError: Codable, Sendable, Equatable {
    package init(index: Int, screenshotID: UUID?, error: Code) {
        self.index = index
        self.screenshotID = screenshotID
        self.error = error
    }

    public enum Code: String, Codable, Sendable {
        case invalidID = "invalid_id"
        case notFound = "not_found"
        case unavailable
        case unreadable
    }

    /// 要求した screenshot_ids の位置。
    public let index: Int
    public let screenshotID: UUID?
    public let error: Code
}

public struct MeetingScreenshotMetadata: Codable, Sendable, Equatable {
    public let id: UUID
    public let meetingID: UUID
    public let capturedAt: Date
    public let elapsedSeconds: Double
    public let timestamp: String
    public let mimeType: String
    public let isReferencedInSummary: Bool
    /// 解析前は nil。
    public let detectedText: String?
    /// AI 生成の説明。解析前は nil。
    public let caption: String?
    /// ディスク上に原本があるときだけ入る。
    public let filePath: String?
    /// 元画像に対する正規化クロップ座標 (`0...1`, 左上原点)。未設定または全面なら nil。
    public let cropRect: ScreenshotCropRect?
}

public struct MeetingScreenshotImage: Sendable, Equatable {
    public let metadata: MeetingScreenshotMetadata
    public let imageData: Data
    public let mimeType: String
}

public enum ProjectWorkspaceType: String, Codable, CaseIterable, Sendable {
    case customer
    case `internal`
    case personal
    case undefined
}

public struct ProjectQuery: Sendable, Equatable {
    public var query: String?
    public var projectID: UUID?
    public var type: ProjectWorkspaceType?

    public init(query: String? = nil, projectID: UUID? = nil, type: ProjectWorkspaceType? = nil) {
        self.query = query
        self.projectID = projectID
        self.type = type
    }
}

public struct ProjectMetadata: Codable, Sendable, Equatable {
    public let projectID: UUID
    public let name: String
    public let path: String
    public let parentProjectID: UUID?
    public let rootProjectID: UUID
    public let explicitType: ProjectWorkspaceType?
    public let effectiveType: ProjectWorkspaceType
    public let typeOwnerProjectID: UUID
    public let isTypeInherited: Bool
    public let directMeetingCount: Int
    public let descendantMeetingCount: Int
    public let description: String
    public let revision: Int
}

public struct ProjectQueryResult: Codable, Sendable, Equatable {
    public let workspace: ScopedWorkspace
    public let projects: [ProjectMetadata]
}

public enum ProjectParentUpdate: Sendable, Equatable {
    case unchanged
    case workspaceRoot
    case project(UUID)
}

public struct ProjectUpdate: Sendable, Equatable {
    public var name: String?
    public var parent: ProjectParentUpdate
    public var description: String?
    public var projectType: ProjectWorkspaceType?
    public var expectedRevision: Int

    public init(
        name: String? = nil,
        parent: ProjectParentUpdate = .unchanged,
        description: String? = nil,
        projectType: ProjectWorkspaceType? = nil,
        expectedRevision: Int
    ) {
        self.name = name
        self.parent = parent
        self.description = description
        self.projectType = projectType
        self.expectedRevision = expectedRevision
    }
}

public struct ProjectMutationResult: Codable, Sendable, Equatable {
    public let project: ProjectMetadata
    public let changed: Bool
    public let affectedProjectIDs: [UUID]
    public let effectiveTypeChangedProjectIDs: [UUID]
}

public struct MeetingProjectMembershipExpectation: Sendable, Equatable {
    public let meetingID: UUID
    public let expectedProjectID: UUID?

    public init(meetingID: UUID, expectedProjectID: UUID?) {
        self.meetingID = meetingID
        self.expectedProjectID = expectedProjectID
    }
}

public struct MeetingProjectMembershipResult: Codable, Sendable, Equatable {
    public let changed: Bool
    public let changedMeetingIDs: [UUID]
    public let projectID: UUID?

    private enum CodingKeys: String, CodingKey {
        case changed
        case changedMeetingIDs = "changedMeetingIds"
        case projectID
    }
}

public typealias JSONValue = DahliaFoundation.JSONValue

public enum MeetingAccessError: Error, LocalizedError, Equatable {
    case workspaceNotFound
    case meetingNotFound
    case databaseUpgradeRequired
    case searchUnavailable
    case searchTimedOut
    case invalidSummaryDocument
    case invalidCursor
    case invalidLimit(maximum: Int)
    case invalidSearchQuery(maximum: Int)
    case searchQueryTooShort(minimum: Int)
    case invalidTimeRange
    case screenshotNotFound
    case screenshotUnavailable
    case screenshotEncodingFailed
    case writeAccessRequired
    case projectNotFound
    case projectConflict(String)
    case invalidProjectName
    case projectHierarchyTooDeep
    case projectAlreadyExists(String)
    case projectFileConflict(String)
    case projectTypeOwnedByRoot
    case meetingMembershipConflict
    case workspaceBusy
    case workspaceRollbackFailed
    case summaryNotFound
    case slidesRevisionConflict
    case summaryVersionConflict
    case summaryScreenshotNotFound
    case invalidSummaryUpdate(String)
    case artifactNotFound

    public var errorDescription: String? {
        switch self {
        case .workspaceNotFound:
            "The configured workspace was not found."
        case .meetingNotFound:
            "The meeting was not found in the configured workspace."
        case .databaseUpgradeRequired:
            "The Dahlia database must be upgraded before meeting access can start. Open Dahlia once, then try again."
        case .searchUnavailable:
            "The search index is unavailable. Open Dahlia and rebuild it before trying again."
        case .searchTimedOut:
            "The search took longer than 30 seconds. Narrow the query and try again."
        case .invalidSummaryDocument:
            "The stored summary document is invalid. Open Dahlia and regenerate the summary."
        case .invalidCursor:
            "The cursor is invalid for the configured workspace or meeting."
        case let .invalidLimit(maximum):
            "The limit must be between 1 and \(maximum)."
        case let .invalidSearchQuery(maximum):
            "The search query must be at most \(maximum) characters."
        case let .searchQueryTooShort(minimum):
            "The search query must be at least \(minimum) characters."
        case .invalidTimeRange:
            "Elapsed time values must be finite and nonnegative, and the start must be before the end."
        case .screenshotNotFound:
            "The screenshot was not found in the configured meeting and workspace."
        case .screenshotUnavailable:
            "This image is not cached. Open Dahlia and connect the account to download it, then retry."
        case .screenshotEncodingFailed:
            "The screenshot could not be prepared for MCP access."
        case .writeAccessRequired:
            "This dahlia-mcp process is read-only. Restart it with --write to use update tools."
        case .projectNotFound:
            "The project was not found in the configured workspace."
        case let .projectConflict(message):
            "Project update conflict: \(message)"
        case .invalidProjectName:
            "Project name must be a non-hidden single path component."
        case .projectHierarchyTooDeep:
            "Projects support one level of subprojects. The parent must be a root project."
        case let .projectAlreadyExists(name):
            "A Project named \(name) already exists under that parent."
        case let .projectFileConflict(path):
            "A directory or file already exists at \(path)."
        case .projectTypeOwnedByRoot:
            "Only a root project can have an explicit project type."
        case .meetingMembershipConflict:
            "At least one meeting no longer has the expected project membership; no meetings were changed."
        case .workspaceBusy:
            "Another Dahlia process is updating this workspace. Refresh the project state and try again."
        case .workspaceRollbackFailed:
            "The workspace update failed and its filesystem rollback also failed."
        case .summaryNotFound:
            "The meeting has no summary yet. Generate the summary in Dahlia before updating it."
        case .slidesRevisionConflict:
            "The slides changed during validation. Read them again and retry the update."
        case .summaryVersionConflict:
            "The summary changed after it was read. Call get_meetings with summary_format structured again before retrying."
        case .summaryScreenshotNotFound:
            "An image block references a screenshot that does not belong to this meeting."
        case let .invalidSummaryUpdate(message):
            message
        case .artifactNotFound:
            "The artifact was not found in the configured workspace."
        }
    }

    public var reasonCode: String {
        switch self {
        case .workspaceNotFound, .meetingNotFound, .projectNotFound, .screenshotNotFound, .summaryNotFound, .artifactNotFound:
            "not_found"
        case .projectConflict, .meetingMembershipConflict, .summaryVersionConflict, .slidesRevisionConflict:
            "revision_conflict"
        case .summaryScreenshotNotFound:
            "invalid_reference"
        case .workspaceBusy:
            "database_busy"
        case .searchUnavailable:
            "search_unavailable"
        case .searchTimedOut:
            "search_timeout"
        default:
            "invalid_input"
        }
    }
}
