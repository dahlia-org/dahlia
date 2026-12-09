import DahliaFoundation
import SwiftUI

package struct ScreenshotManagementToolbar: View {
    @Binding var minimumWidth: Double
    @Binding var isSelecting: Bool
    package let selectedCount: Int
    package let canSelectAll: Bool
    package let isDeletionDisabled: Bool
    package let selectAll: () -> Void
    package let deleteSelected: () -> Void

    package var body: some View {
        HStack {
            Slider(
                value: $minimumWidth,
                in: ScreenshotGridSizing.minimumWidth ... ScreenshotGridSizing.maximumWidth
            ) {
                Text(L10n.layout)
            } minimumValueLabel: {
                Image(systemName: "square.grid.3x3")
                    .dahliaFixedSymbol()
                    .accessibilityLabel(L10n.small)
            } maximumValueLabel: {
                Image(systemName: "rectangle.grid.1x2")
                    .dahliaFixedSymbol()
                    .accessibilityLabel(L10n.large)
            }
            .frame(minWidth: 140, maxWidth: 220)
            .help(L10n.layout)

            Spacer()

            if isSelecting {
                Text(L10n.selectedCount(selectedCount))
                    .foregroundStyle(DahliaDesign.secondaryTextColor)

                Button(L10n.selectAll, action: selectAll)
                    .disabled(!canSelectAll)

                Button(L10n.delete, systemImage: "trash", role: .destructive, action: deleteSelected)
                    .disabled(selectedCount == 0 || isDeletionDisabled)
            }

            Button(isSelecting ? L10n.done : L10n.select) {
                isSelecting.toggle()
            }
            .disabled(!isSelecting && isDeletionDisabled)
        }
        .buttonStyle(.dahlia())
    }

    package init(
        minimumWidth: Binding<Double>,
        isSelecting: Binding<Bool>,
        selectedCount: Int,
        canSelectAll: Bool,
        isDeletionDisabled: Bool,
        selectAll: @escaping () -> Void,
        deleteSelected: @escaping () -> Void
    ) {
        self.selectedCount = selectedCount
        self.canSelectAll = canSelectAll
        self.isDeletionDisabled = isDeletionDisabled
        self.selectAll = selectAll
        self.deleteSelected = deleteSelected
        self._minimumWidth = minimumWidth
        self._isSelecting = isSelecting
    }
}
