import SwiftUI

struct ChatContextDivider: View {
    let context: ChatContext?
    var meetingHoverCard: ((UUID) async -> MeetingSidebarHoverCard?)?

    @State private var hoverController = DahliaWindowHeaderHelpController()
    @State private var details = ChatMeetingDetailsPresentation()
    @State private var isHovered = false

    var body: some View {
        ChatTimelineDivider(title: title, systemImage: systemImage, accessibilityLabel: accessibilityLabel) { label in
            Group {
                if meetingID != nil, meetingHoverCard != nil {
                    Button {
                        if let meetingID { details.present(meetingID, mode: .explicit) }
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
                    get: { details.isPresented },
                    set: { if !$0 { dismissDetails() } }
                ),
                arrowEdge: .bottom
            ) {
                VStack(spacing: 8) {
                    switch details.state {
                    case .closed:
                        EmptyView()
                    case .loading:
                        ProgressView()
                            .accessibilityLabel(L10n.loadingMeetings)
                            .padding(16)
                    case let .loaded(card):
                        card
                    case .unavailable:
                        Text(L10n.meetingUnavailable)
                            .font(.dahliaBody)
                            .padding(16)
                    }
                    if details.isExplicit {
                        Button(L10n.close, action: dismissDetails)
                            .keyboardShortcut(.cancelAction)
                            .padding(.bottom, 8)
                    }
                }
            }
        }
        .task(id: details.request) {
            guard let request = details.request, let meetingHoverCard else { return }
            await details.load(request, using: meetingHoverCard)
        }
        .onChange(of: hoverController.visibleHelpID) { syncHoverDetails() }
        .onChange(of: details.isPresented) {
            if !details.isPresented { hoverController.dismissAll() }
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
        guard let meetingID, meetingHoverCard != nil, !details.isExplicit else { return }
        if isHovering {
            hoverController.hoverBegan(for: meetingID)
        } else {
            hoverController.hoverEnded(for: meetingID)
        }
        syncHoverDetails()
    }

    private func syncHoverDetails() {
        guard !details.isExplicit else { return }
        if let id = hoverController.visibleHelpID {
            if details.request?.meetingID != id { details.present(id, mode: .hover) }
        } else {
            details.dismiss()
        }
    }

    private func dismissDetails() {
        details.dismiss()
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
