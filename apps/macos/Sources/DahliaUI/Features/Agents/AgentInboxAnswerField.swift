import DahliaFoundation
import SwiftUI

package struct AgentInboxAnswerField: View {
    @Binding var text: String
    package let onSubmit: () -> Void

    package var body: some View {
        Text(text.isEmpty ? " " : text)
            .font(.dahliaBody)
            .lineLimit(1 ... 4)
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hidden()
            .accessibilityHidden(true)
            .overlay {
                AgentInboxAnswerEditor(text: $text, onSubmit: onSubmit)
            }
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(L10n.agentBotAnswerPlaceholder)
                        .font(.dahliaBody)
                        .foregroundStyle(.tertiary)
                        .padding(6)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .background(.background, in: .rect(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.quaternary) }
    }
}
