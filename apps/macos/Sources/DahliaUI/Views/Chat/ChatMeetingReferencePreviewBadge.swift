import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct ChatMeetingReferencePreviewBadge: View {
    package let name: String
    package let reference: ChatMeetingReference?
    @State private var isDetailPresented = false
    @State private var isHoverPresentation = false

    package var body: some View {
        Button(action: showDetails) {
            ChatMeetingReferenceBadge(name: name)
        }
        .buttonStyle(.plain)
        .onHover(perform: showDetailsOnHover)
        .popover(isPresented: $isDetailPresented, arrowEdge: .top) {
            ChatMeetingReferenceDetailView(name: name, reference: reference)
        }
        .accessibilityValue(accessibilityValue)
        .accessibilityHint(L10n.showMeetingReferenceDetails)
    }

    private var accessibilityValue: String {
        reference?.recordingStartedAt.formatted(
            .dateTime.year().month(.abbreviated).day().hour().minute()
        ) ?? L10n.meetingUnavailable
    }

    private func showDetails() {
        isHoverPresentation = false
        isDetailPresented = true
    }

    private func showDetailsOnHover(_ isHovering: Bool) {
        if isHovering {
            isHoverPresentation = true
            isDetailPresented = true
        } else if isHoverPresentation {
            isDetailPresented = false
        }
    }

}
