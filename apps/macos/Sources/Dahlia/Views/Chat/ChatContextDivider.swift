import SwiftUI

struct ChatContextDivider: View {
    let context: ChatContext?
    var meetingHoverCard: ((UUID) async -> MeetingSidebarHoverCard?)?

    @State private var hoverController = DahliaWindowHeaderHelpController()
    @State private var hoverCard: MeetingSidebarHoverCard?

    var body: some View {
        ChatTimelineDivider(title: title, systemImage: systemImage, accessibilityLabel: accessibilityLabel) { label in
            label
                .onHover(perform: updateHover)
                .popover(
                    isPresented: Binding(
                        get: { hoverCard != nil && hoverController.visibleHelpID != nil },
                        set: { if !$0 { hoverController.dismissAll() } }
                    ),
                    arrowEdge: .bottom
                ) {
                    hoverCard
                }
        }
        .task(id: hoverController.visibleHelpID) {
            guard let meetingID = hoverController.visibleHelpID, let meetingHoverCard else { return }
            let card = await meetingHoverCard(meetingID)
            guard !Task.isCancelled else { return }
            hoverCard = card
        }
        .onDisappear { hoverController.dismissAll() }
    }

    var title: String {
        guard let context else { return L10n.noMeetingSelected }
        let displayName = context.displayName.nilIfBlank ?? L10n.newMeeting
        return context.isDraft ? L10n.chatMeetingDraft(displayName) : displayName
    }

    var systemImage: String {
        switch context {
        case .meeting, .meetingDraft: "doc.text"
        case .project, nil: "rectangle.3.group"
        }
    }

    var accessibilityLabel: String {
        L10n.chatContextChanged(title)
    }

    private var meetingID: UUID? {
        switch context {
        case let .meeting(id, _, _): id
        case let .meetingDraft(id, _, _): id
        case .project, nil: nil
        }
    }

    private func updateHover(_ isHovering: Bool) {
        guard let meetingID, meetingHoverCard != nil else { return }
        if isHovering {
            hoverCard = nil
            hoverController.hoverBegan(for: meetingID)
        } else {
            hoverController.hoverEnded(for: meetingID)
        }
    }
}

/// A labeled rule across the conversation that marks where something changed.
struct ChatTimelineDivider<LabelContent: View>: View {
    let title: String
    let systemImage: String
    var accessibilityLabel: String?
    let label: (Label<Text, Image>) -> LabelContent

    var body: some View {
        HStack(spacing: ChatDesign.contextDividerSpacing) {
            rule
            label(Label(title, systemImage: systemImage))
            rule
        }
        .lineLimit(1)
        .font(.system(size: DahliaTypography.size(offset: -4)))
        .foregroundStyle(DahliaDesign.secondaryTextColor)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel ?? title)
    }

    private var rule: some View {
        Rectangle()
            .fill(.separator)
            .frame(maxWidth: .infinity)
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}

extension ChatTimelineDivider where LabelContent == Label<Text, Image> {
    init(title: String, systemImage: String, accessibilityLabel: String? = nil) {
        self.init(title: title, systemImage: systemImage, accessibilityLabel: accessibilityLabel) { $0 }
    }
}
