import SwiftUI

package struct ChatActionButton: View {
    package let label: String
    package let systemImage: String
    package let isEnabled: Bool
    package let action: () -> Void

    package var body: some View {
        Button(action: action) {
            Label(label, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .dahliaFixedSymbol()
                .frame(width: ChatDesign.controlSize, height: ChatDesign.controlSize)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .background(.primary.opacity(isEnabled ? 0.85 : 0.32), in: Circle())
        .disabled(!isEnabled)
        .help(label)
    }

}
