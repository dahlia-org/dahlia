import SwiftUI

package struct ChatAttachmentValidationView: View {
    package let message: String

    package var body: some View {
        Label(message, systemImage: "info.circle")
            .font(.dahliaBody)
            .foregroundStyle(DahliaDesign.secondaryTextColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
    }

}
