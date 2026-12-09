import SwiftUI

package struct DahliaSheetActionBar<Actions: View>: View {
    package let alignsActionsTrailing: Bool
    @ViewBuilder let actions: Actions

    package init(
        alignsActionsTrailing: Bool = true,
        @ViewBuilder actions: () -> Actions
    ) {
        self.alignsActionsTrailing = alignsActionsTrailing
        self.actions = actions()
    }

    package var body: some View {
        HStack(spacing: 8) {
            if alignsActionsTrailing {
                Spacer(minLength: 12)
            }
            actions
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
