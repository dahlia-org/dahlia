import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct ChatMeetingReferenceBar: View {
    package let referenceIDs: [UUID]
    package let referencesByID: [UUID: ChatMeetingReference]
    package let onRemove: (UUID) -> Void

    package var body: some View {
        FlowLayout(spacing: 6, rowSpacing: 6) {
            ForEach(referenceIDs, id: \.self) { id in
                let reference = referencesByID[id]
                let referenceName = reference?.name ?? L10n.meetingUnavailable
                ZStack(alignment: .topTrailing) {
                    ChatMeetingReferencePreviewBadge(
                        name: referenceName,
                        reference: reference
                    )
                    Button(
                        L10n.removeMeetingReference(referenceName),
                        systemImage: "xmark.circle.fill"
                    ) {
                        onRemove(id)
                    }
                    .labelStyle(.iconOnly)
                    .dahliaFixedSymbol()
                    .buttonStyle(.plain)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(DahliaDesign.secondaryTextColor)
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
                    .offset(x: 5, y: -5)
                    .help(L10n.removeMeetingReference(referenceName))
                }
            }
        }
        .padding(.top, 4)
        .padding(.horizontal, 8)
    }

}
