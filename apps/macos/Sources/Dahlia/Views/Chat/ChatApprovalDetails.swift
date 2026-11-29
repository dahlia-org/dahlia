import SwiftUI

struct ChatApprovalDetails: View {
    let request: ChatApprovalRequest

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let reason = request.reason {
                    Text(reason)
                        .font(.dahliaBody)
                }

                switch request.kind {
                case .commandExecution:
                    ChatCommandApprovalDetails(request: request)
                case .fileChange:
                    ChatFileApprovalDetails(request: request)
                case .mcpToolCall:
                    ChatMCPApprovalDetails(request: request)
                case .confirmation:
                    EmptyView()
                }

                if request.reviewability != .ready {
                    Text(reviewabilityMessage)
                        .font(.dahliaSecondary)
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
        .frame(maxHeight: 180)
    }

    private var reviewabilityMessage: String {
        switch request.reviewability {
        case .ready: ""
        case .tooLarge: L10n.chatApprovalDetailsTooLarge
        case .unsupported: L10n.chatApprovalUnsupportedScope
        }
    }
}

private struct ChatCommandApprovalDetails: View {
    let request: ChatApprovalRequest

    var body: some View {
        if request.command != nil || request.cwd != nil {
            VStack(alignment: .leading, spacing: 6) {
                if let command = request.command {
                    ChatMarkdownTextView(blocks: [.code(language: nil, text: command)])
                }
                if let cwd = request.cwd {
                    Text(cwd)
                        .font(.dahliaSecondary.monospaced())
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                }
            }
            .approvalDetailRegion()
        }

    }
}

private struct ChatMCPApprovalDetails: View {
    let request: ChatApprovalRequest

    var body: some View {
        if request.mcpServer != nil || request.mcpTool != nil || request.mcpArguments != nil {
            VStack(alignment: .leading, spacing: 6) {
                if let server = request.mcpServer, let tool = request.mcpTool {
                    Text("\(server).\(tool)")
                        .font(.dahliaBody.weight(.medium).monospaced())
                }
                if let arguments = request.mcpArguments {
                    ChatMarkdownTextView(blocks: [.code(language: "json", text: arguments)])
                }
            }
            .approvalDetailRegion()
        }
    }
}

private struct ChatFileApprovalDetails: View {
    let request: ChatApprovalRequest

    var body: some View {
        if !request.fileChanges.isEmpty || request.grantRoot != nil {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(request.fileChanges.enumerated(), id: \.offset) { _, change in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title(for: change))
                            .font(.dahliaSecondary.weight(.medium).monospaced())
                        if !change.diff.isEmpty {
                            ChatMarkdownTextView(blocks: [.code(language: "diff", text: change.diff)])
                        }
                    }
                }
                if let grantRoot = request.grantRoot {
                    Text(grantRoot)
                        .font(.dahliaSecondary.monospaced())
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                }
            }
            .approvalDetailRegion()
        }
    }

    private func title(for change: ChatApprovalRequest.FileChange) -> String {
        switch change.kind {
        case .add:
            L10n.chatApprovalAddFile(change.path)
        case .delete:
            L10n.chatApprovalDeleteFile(change.path)
        case let .update(movePath: .some(movePath)):
            L10n.chatApprovalMoveFile(change.path, to: movePath)
        case .update(movePath: nil):
            L10n.chatApprovalUpdateFile(change.path)
        }
    }
}

private extension View {
    func approvalDetailRegion() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(.quaternary, in: .rect(cornerRadius: DahliaDesign.Field.cornerRadius))
    }
}
