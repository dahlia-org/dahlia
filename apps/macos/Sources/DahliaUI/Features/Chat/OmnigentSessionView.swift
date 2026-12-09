import AppKit
import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import SwiftUI

/// An Omnigent session's conversation in the main area, read-only and kept current over SSE.
package struct OmnigentSessionView: View {
    @Environment(\.resourceLocator) private var resources
    @Preference(UIPreferenceKeys.chatContentWidth) private var chatContentWidth = ContentWidth.chatDefault
    package let headerLeadingInset: CGFloat
    @State private var model: OmnigentSessionModel

    package init(connectionID: UUID, sessionID: String, oauth: DatabricksOAuthService, headerLeadingInset: CGFloat) {
        self.headerLeadingInset = headerLeadingInset
        _model = State(initialValue: OmnigentSessionModel(connectionID: connectionID, sessionID: sessionID, oauth: oauth))
    }

    package var body: some View {
        VStack(spacing: 0) {
            DahliaWindowHeader {
                if headerLeadingInset > 0 {
                    Color.clear
                        .frame(width: headerLeadingInset - DahliaDesign.windowHeaderGroupSpacing)
                        .accessibilityHidden(true)
                }
                HStack(spacing: 8) {
                    OmnigentLogo()
                    Text(L10n.omnigent).fixedSize()
                    Text("/").foregroundStyle(DahliaDesign.secondaryTextColor).accessibilityHidden(true)
                    Text(model.title?.nilIfBlank ?? model.sessionID)
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                        .lineLimit(1)
                        .layoutPriority(-1)
                }
                .font(.dahliaBody)
                .foregroundStyle(DahliaDesign.primaryTextColor)

                Spacer(minLength: 8)

                if let webURL = model.webURL {
                    DahliaWindowHeaderIconButton(label: L10n.omnigentOpenInBrowser, systemImage: "safari") {
                        NSWorkspace.shared.open(webURL)
                    }
                }
            }

            ChatWebSurface(
                resourceLocator: resources,
                contentID: model.sessionID,
                rows: rows,
                baseSize: DahliaTypography.baseSize,
                maxWidth: chatContentWidth.maxWidth
            )
            statusRow
                .frame(maxWidth: chatContentWidth.maxWidth, alignment: .leading)
                .padding(.horizontal, ChatDesign.contentHorizontalPadding)
                .frame(maxWidth: .infinity)
        }
        .task { await model.follow() }
    }

    private var rows: [ChatWebRow] {
        let builder = ChatWebRowBuilder()
        var rows = model.messages.flatMap { message in
            builder.rows(
                for: ChatMessage(id: message.id, role: message.role == "user" ? .user : .assistant, text: message.text),
                id: message.id,
                showsFooter: true
            )
        }
        if !model.streamingText.isEmpty {
            rows += builder.rows(
                for: ChatMessage(id: "streaming", role: .assistant, text: model.streamingText, isStreaming: true),
                id: "streaming",
                showsFooter: true
            )
        } else if model.isRunning {
            rows.append(.thinking(.init(id: "thinking", text: L10n.chatThreadRunning)))
        }
        return rows
    }

    @ViewBuilder
    private var statusRow: some View {
        if let error = model.error {
            Label(error, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
                .textSelection(.enabled)
        } else if !model.isLoaded {
            ProgressView().controlSize(.small)
        } else if model.messages.isEmpty, model.streamingText.isEmpty {
            Text(L10n.omnigentNoMessages).foregroundStyle(DahliaDesign.secondaryTextColor)
        }
        if model.status == "failed" {
            Label(L10n.chatRunStatus("failed"), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        }
    }
}

/// Omnigent's starfish mark, at the size of the text beside it.
package struct OmnigentLogo: View {
    @Environment(\.resourceLocator) private var resources
    package static func image(resources: ResourceLocator) -> Image? { resources.image(forResource: "IntegrationOmnigent").map { Image(nsImage: $0) } }

    package var body: some View {
        if let image = Self.image(resources: resources) {
            image
                .resizable()
                .scaledToFit()
                .frame(width: DahliaTypography.size(), height: DahliaTypography.size())
                .accessibilityHidden(true)
        }
    }
}
