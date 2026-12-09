import DahliaFoundation
import SwiftUI

package struct SetupTourActionBarView: View {
    package let step: SetupTourStep
    package let steps: [SetupTourStep]
    package let canGoBack: Bool
    package let canContinue: Bool
    package let isCompleting: Bool
    package let onBack: () -> Void
    package let onContinue: () -> Void

    package var body: some View {
        ZStack {
            HStack {
                Button(action: onBack) {
                    Text(L10n.back)
                        .frame(minWidth: 96, minHeight: 28)
                }
                .buttonStyle(.dahlia())
                .controlSize(.large)
                .disabled(!canGoBack)

                Spacer(minLength: 24)

                Button(action: onContinue) {
                    Group {
                        if isCompleting {
                            ProgressView()
                                .accessibilityLabel(primaryLabel)
                        } else {
                            Text(primaryLabel)
                        }
                    }
                    .frame(minWidth: 116, minHeight: 28)
                }
                .buttonStyle(.dahlia(.primary))
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(!canContinue)
            }

            SetupTourProgressOverlayView(currentStep: step, steps: steps)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private var primaryLabel: String {
        step == .completion ? L10n.startDahlia : L10n.continueAction
    }

    package init(
        step: SetupTourStep,
        steps: [SetupTourStep],
        canGoBack: Bool,
        canContinue: Bool,
        isCompleting: Bool,
        onBack: @escaping () -> Void,
        onContinue: @escaping () -> Void
    ) {
        self.step = step
        self.steps = steps
        self.canGoBack = canGoBack
        self.canContinue = canContinue
        self.isCompleting = isCompleting
        self.onBack = onBack
        self.onContinue = onContinue
    }
}
