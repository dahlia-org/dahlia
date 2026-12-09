import DahliaFoundation
import SwiftUI

package struct DetailErrorBanner: View {
    package let message: String
    package let tint: Color
    package var onDismiss: (() -> Void)?

    package var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .dahliaFixedSymbol()
                .foregroundStyle(.orange)
            Text(message)
                .font(.dahliaBody)
                .foregroundStyle(tint)
            Spacer()
            if let onDismiss {
                ChatIconButton(label: L10n.close, systemImage: "xmark", size: 22, action: onDismiss)
                    .foregroundStyle(DahliaDesign.secondaryTextColor)
            }
        }
        .padding(8)
        .background(
            Color.orange.opacity(0.08),
            in: RoundedRectangle(cornerRadius: DahliaDesign.Feedback.cornerRadius)
        )
        .padding(.horizontal, DahliaDesign.detailHorizontalPadding)
        .padding(.vertical, 4)
    }

}
