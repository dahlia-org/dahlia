import DahliaFoundation
import SwiftUI

package struct AgentSkillDetailView: View {
    @Environment(\.resourceLocator) private var resources
    package let skill: ChatSlashCommand
    package let onClose: () -> Void
    @State private var content: String?
    @State private var errorMessage: String?

    package var body: some View {
        ZStack {
            DahliaModalBackdrop(action: onClose)

            VStack(alignment: .leading, spacing: 16) {
                Text(skill.displayName)
                    .font(.dahliaTitle2)
                    .accessibilityAddTraits(.isHeader)
                if let description = skill.description {
                    Text(description).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Group {
                    if let content {
                        // The page scrolls the skill itself and lays it out outside the app's MainActor.
                        ChatWebSurface(
                            resourceLocator: resources,
                            contentID: skill.id,
                            rows: [.assistant(.init(id: "skill", markdown: content, reasoningTitle: "", tools: []))],
                            baseSize: DahliaTypography.baseSize
                        )
                    } else if let errorMessage {
                        Text(errorMessage).foregroundStyle(.red)
                    } else if skill.skillFileURL == nil {
                        Text(L10n.agentSkillContentUnavailable).foregroundStyle(.secondary)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                HStack {
                    Spacer()
                    Button(L10n.close, action: onClose)
                        .buttonStyle(.dahlia())
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(24)
            .frame(maxWidth: 720, minHeight: 360, maxHeight: 600)
            .dahliaModalSurface()
        }
        .font(.dahliaBody)
        .transition(.identity)
        .task { await loadContent() }
    }

    private func loadContent() async {
        guard let file = skill.skillFileURL else { return }
        do {
            let text = try await Self.readMarkdown(file)
            guard !Task.isCancelled else { return }
            content = text
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    package nonisolated static func markdownBody(from text: String) -> String {
        guard let frontmatter = text.range(of: #"\A---\h*\R(?:[^\r\n]*\R)*?---\h*(?:\R|\z)"#, options: .regularExpression) else {
            return text
        }
        return String(text[frontmatter.upperBound...])
    }

    @concurrent
    private nonisolated static func readMarkdown(_ file: URL) async throws -> String {
        try markdownBody(from: String(contentsOf: file, encoding: .utf8))

    }

}
