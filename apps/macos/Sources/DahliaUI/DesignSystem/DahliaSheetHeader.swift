import SwiftUI

package struct DahliaSheetHeader: View {
    package let title: String

    package var body: some View {
        DahliaWindowHeader(allowsWindowDragging: false) {
            Text(title)
                .font(.dahliaHeadline)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 12)
        }
    }

}
