import DahliaFoundation
import Foundation

package struct ChatApprovalRequest: Identifiable, Equatable, Sendable {
    package struct FileChange: Equatable, Sendable {
        package enum Kind: Equatable, Sendable {
            case add
            case delete
            case update(movePath: String?)
        }

        package let path: String
        package let diff: String
        package let kind: Kind

        package init(path: String, diff: String, kind: Kind = .update(movePath: nil)) {
            self.path = path
            self.diff = diff
            self.kind = kind
        }
    }

    package enum Kind: Equatable, Sendable {
        case commandExecution
        case fileChange
        case mcpToolCall
        /// A yes-or-no question from a Pi extension, such as pi-mcp-elicitation's request to open a page; `reason` holds it.
        case confirmation
    }

    package enum Reviewability: Equatable, Sendable {
        case ready
        case tooLarge
        case unsupported
    }

    package let id: String
    package let itemID: String?
    package let kind: Kind
    package let command: String?
    package let cwd: String?
    package let fileChanges: [FileChange]
    package let mcpServer: String?
    package let mcpTool: String?
    package let mcpArguments: String?
    package let grantRoot: String?
    package let reason: String?
    package let reviewability: Reviewability
    package let actions: [ChatApprovalAction]

    package var canApprove: Bool {
        guard reviewability == .ready,
              grantRoot == nil,
              actions.contains(where: { $0 != .deny }) else { return false }
        return switch kind {
        case .commandExecution: command?.nilIfBlank != nil
        case .fileChange: !fileChanges.isEmpty
        case .mcpToolCall:
            mcpServer?.nilIfBlank != nil
                && mcpTool?.nilIfBlank != nil
                && mcpArguments != nil
        case .confirmation: reason?.nilIfBlank != nil
        }
    }

    package var rejectionDecision: ChatApprovalDecision {
        actions.contains(.deny) ? .decline : .cancel
    }

    package init(
        id: String,
        itemID: String? = nil,
        kind: Kind,
        command: String? = nil,
        cwd: String? = nil,
        fileChanges: [FileChange] = [],
        mcpServer: String? = nil,
        mcpTool: String? = nil,
        mcpArguments: String? = nil,
        grantRoot: String? = nil,
        reason: String? = nil,
        reviewability: Reviewability = .ready,
        actions: [ChatApprovalAction]? = nil
    ) {
        self.id = id
        self.itemID = itemID
        self.kind = kind
        self.command = command
        self.cwd = cwd
        self.fileChanges = fileChanges
        self.mcpServer = mcpServer
        self.mcpTool = mcpTool
        self.mcpArguments = mcpArguments
        self.grantRoot = grantRoot
        self.reason = reason
        self.reviewability = reviewability
        self.actions = actions ?? Self.defaultActions(kind: kind, reviewability: reviewability)
    }

    private static func defaultActions(
        kind: Kind,
        reviewability: Reviewability
    ) -> [ChatApprovalAction] {
        guard reviewability == .ready else { return [.deny] }
        return kind == .fileChange
            ? [.allowOnce, .allowSameFilesForSession, .deny]
            : [.allowOnce, .deny]
    }
}
