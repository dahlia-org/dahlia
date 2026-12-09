import DahliaAI
import SwiftUI

package struct ChatApprovalDetails: View {
    package let request: ChatApprovalRequest

    package var body: some View {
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

                if let message = request.reviewabilityMessage {
                    Text(message)
                        .font(.dahliaSecondary)
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
        .frame(maxHeight: 180)
    }

}

private struct ChatCommandApprovalDetails: View {
    package let request: ChatApprovalRequest

    package var body: some View {
        if request.command != nil || request.cwd != nil {
            VStack(alignment: .leading, spacing: 6) {
                if let command = request.command {
                    ChatApprovalCode(text: command)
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
    package let request: ChatApprovalRequest

    package var body: some View {
        if request.mcpServer != nil || request.mcpTool != nil || request.mcpArguments != nil {
            VStack(alignment: .leading, spacing: 6) {
                if let server = request.mcpServer, let tool = request.mcpTool {
                    Text("\(server).\(tool)")
                        .font(.dahliaBody.weight(.medium).monospaced())
                }
                if let arguments = request.mcpArguments {
                    ChatApprovalCode(text: arguments)
                }
            }
            .approvalDetailRegion()
        }
    }

}

private struct ChatFileApprovalDetails: View {
    package let request: ChatApprovalRequest

    package var body: some View {
        if !request.fileChanges.isEmpty || request.grantRoot != nil {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(request.fileChanges.enumerated(), id: \.offset) { _, change in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ChatApprovalRequest.title(for: change))
                            .font(.dahliaSecondary.weight(.medium).monospaced())
                        if !change.diff.isEmpty {
                            ChatApprovalCode(text: change.diff)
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

}

/// A command, its arguments, or a diff, as the text it is.
private struct ChatApprovalCode: View {
    package let text: String

    package var body: some View {
        Text(text)
            .font(.dahliaSecondary.monospaced())
            .frame(maxWidth: .infinity, alignment: .leading)
    }

}

private extension View {
    func approvalDetailRegion() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(.quaternary, in: .rect(cornerRadius: DahliaDesign.Field.cornerRadius))
    }
}
