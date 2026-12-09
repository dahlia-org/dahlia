import SwiftUI

package struct BatchTranscriptionInfoBanner: View {
    package let message: String
    package let systemImage: String
    package let showsProgress: Bool
    package let actionTitle: String?
    package let isActionEnabled: Bool
    package let onAction: () -> Void

    package var body: some View {
        HStack {
            Label(message, systemImage: systemImage)
            if showsProgress {
                ProgressView()
                    .controlSize(.small)
            }
            Spacer()
            if let actionTitle {
                Button(actionTitle, action: onAction)
                    .buttonStyle(.dahlia(.primary))
                    .disabled(!isActionEnabled)
            }
        }
        .padding()
        .background(
            .blue.opacity(0.08),
            in: RoundedRectangle(cornerRadius: DahliaDesign.Feedback.cornerRadius)
        )
        .padding(.horizontal, DahliaDesign.detailHorizontalPadding)
        .padding(.vertical, 4)
    }

    package init(
        message: String,
        systemImage: String,
        showsProgress: Bool,
        actionTitle: String? = nil,
        isActionEnabled: Bool,
        onAction: @escaping () -> Void
    ) {
        self.message = message
        self.systemImage = systemImage
        self.showsProgress = showsProgress
        self.actionTitle = actionTitle
        self.isActionEnabled = isActionEnabled
        self.onAction = onAction
    }
}
