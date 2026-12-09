import SwiftUI

package struct SetupTourStepHeaderView: View {
    package let step: SetupTourStep

    package var body: some View {
        VStack(spacing: 8) {
            Text(step.title)
                .font(.dahliaLargeTitle)
                .bold()
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)

            Text(step.description)
                .font(.dahliaTitle3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 820)
    }

}
