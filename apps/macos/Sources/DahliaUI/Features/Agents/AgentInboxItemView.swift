import DahliaAI
import DahliaFoundation
import SwiftUI

package struct AgentInboxItemView: View {
    package let item: AgentItemRecord
    package let model: AgentInboxModel
    package let onOpenAgent: (AgentRecord) -> Void
    @State private var isAgentHovered = false
    @Environment(MainWindowNavigation.self) private var navigation

    package var body: some View {
        let options = (try? JSONDecoder().decode([String].self, from: Data(item.options.utf8))) ?? []
        return VStack(alignment: .leading, spacing: 6) {
            // The kind and time, with the action that clears the Item at the top right; the title gets the whole width.
            HStack(alignment: .center, spacing: 8) {
                if let agent = model.agents[item.agentID] {
                    Button { onOpenAgent(agent) } label: {
                        AgentAvatarView(avatar: agent.avatar, color: agent.color, size: 24)
                            .opacity(isAgentHovered ? 0.75 : 1)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .onHover { isAgentHovered = $0 }
                    .help(agent.name)
                    .accessibilityLabel(agent.name)
                }
                Self.kindBadge(item.kind)
                Text(item.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.dahliaSecondary).foregroundStyle(.secondary)
                Spacer()
                // Dismissing drops a question or suggestion, so it reads as destructive; a report is only marked seen.
                Button(item.kind == "report" ? L10n.agentBotSeen : L10n.agentBotDismiss) { Task { await model.dismiss(item) } }
                    .buttonStyle(.dahlia(item.kind == "report" ? .secondary : .destructive))
                    .font(.dahliaSecondary)
            }
            if let error = model.actionErrors[item.id] {
                Text(error).foregroundStyle(.red).textSelection(.enabled)
            }
            Text(item.title).font(.dahliaHeadline).fixedSize(horizontal: false, vertical: true)
            if !item.body.isEmpty { Text(item.body).textSelection(.enabled) }
            if item.kind == "question" {
                // One full-width button per option, so a long option reads in full.
                ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                    Button { Task { await model.answer(item, with: option) } } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(option).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            if index == item.recommended { Text(L10n.agentBotRecommended).font(.dahliaSecondary) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.dahlia(index == item.recommended ? .primary : .secondary))
                }
                HStack {
                    AgentInboxAnswerField(text: Binding(get: { model.answers[item.id] ?? "" }, set: { model.answers[item.id] = $0 })) {
                        Task { await model.answer(item, with: model.answers[item.id] ?? "") }
                    }
                    Button(L10n.agentBotAnswerSend) { Task { await model.answer(item, with: model.answers[item.id] ?? "") } }
                        .disabled((model.answers[item.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            let thread = item.taskID.flatMap { model.taskThreads[$0] }
            if item.kind == "suggestion" || thread != nil {
                HStack {
                    Spacer()
                    if let thread {
                        Button(L10n.agentBotOpenThread) { navigation.openThread(thread) }
                    }
                    if item.kind == "suggestion" {
                        Button(L10n.agentBotAccept) { Task { await model.answer(item, with: L10n.agentBotAccepted) } }
                            .buttonStyle(.dahlia(.primary))
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    /// The three kinds `item_create` accepts, each with its own symbol and color.
    private static func kindBadge(_ kind: String) -> some View {
        let (title, symbol, tint): (String, String, Color) = switch kind {
        case "question": (L10n.agentBotKindQuestion, "questionmark.circle.fill", .orange)
        case "suggestion": (L10n.agentBotKindSuggestion, "lightbulb.fill", .accentColor)
        default: (L10n.agentBotKindReport, "doc.text.fill", .secondary)
        }
        return HStack(spacing: 3) {
            Image(systemName: symbol).accessibilityHidden(true)
            Text(title)
        }
        .font(.dahliaSecondary)
        .foregroundStyle(tint)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(tint.opacity(0.12), in: .capsule)
    }

}
