import SwiftUI

struct ChatContextDivider: View {
    let context: ChatContext?
    var meetingHoverCard: ((UUID) async -> MeetingSidebarHoverCard?)?

    @State private var hoverController = DahliaWindowHeaderHelpController()
    @State private var hoverCard: MeetingSidebarHoverCard?
    @State private var showsDetails = false
    @State private var isHovered = false

    private var visibleMeetingID: UUID? {
        showsDetails ? meetingID : hoverController.visibleHelpID
    }

    var body: some View {
        ChatTimelineDivider(title: title, systemImage: systemImage, accessibilityLabel: accessibilityLabel) { label in
            Group {
                if meetingID != nil, meetingHoverCard != nil {
                    Button {
                        showsDetails = true
                        hoverController.dismissAll()
                    } label: {
                        label
                            .contentShape(.rect)
                            .background(
                                isHovered ? DahliaDesign.contentHighlightColor : .clear,
                                in: .rect(cornerRadius: DahliaDesign.Highlight.compactCornerRadius)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(L10n.showMeetingReferenceDetails)
                } else {
                    label
                }
            }
            .onHover(perform: updateHover)
            .popover(
                isPresented: Binding(
                    get: { hoverCard != nil && visibleMeetingID != nil },
                    set: { if !$0 { dismissDetails() } }
                ),
                arrowEdge: .bottom
            ) {
                VStack(spacing: 8) {
                    hoverCard
                    if showsDetails {
                        Button(L10n.close, action: dismissDetails)
                            .keyboardShortcut(.cancelAction)
                            .padding(.bottom, 8)
                    }
                }
            }
        }
        .task(id: visibleMeetingID) {
            guard let meetingID = visibleMeetingID, let meetingHoverCard else { return }
            let card = await meetingHoverCard(meetingID)
            guard !Task.isCancelled else { return }
            guard let card else {
                dismissDetails()
                return
            }
            hoverCard = card
        }
        .onDisappear(perform: dismissDetails)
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
        isHovered = isHovering
        guard let meetingID, meetingHoverCard != nil, !showsDetails else { return }
        if isHovering {
            hoverCard = nil
            hoverController.hoverBegan(for: meetingID)
        } else {
            hoverController.hoverEnded(for: meetingID)
        }
    }

    private func dismissDetails() {
        showsDetails = false
        hoverController.dismissAll()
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
                .accessibilityLabel(accessibilityLabel ?? title)
            rule
        }
        .lineLimit(1)
        .font(.system(size: DahliaTypography.size(offset: -4)))
        .foregroundStyle(DahliaDesign.secondaryTextColor)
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
