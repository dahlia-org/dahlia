import DahliaFoundation
import SwiftUI

package struct ChatEmptyStateView: View {
    package let hasRecentThreads: Bool
    package let showsProjectOrganizationShortcut: Bool
    package let isProjectOrganizationShortcutEnabled: Bool
    package let onOrganizeRecentMeetingsAndProjects: () -> Void
    package let meetingReviewShortcutTitle: String?
    package let isMeetingReviewShortcutEnabled: Bool
    package let onReviewMeeting: () -> Void
    package let onShowAll: () -> Void

    @State private var hoveredPreset: Preset?
    @State private var hoveredHistory = false

    package var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if showsProjectOrganizationShortcut || meetingReviewShortcutTitle != nil {
                    presetSection
                }

                if hasRecentThreads {
                    Button(action: onShowAll) {
                        Label(L10n.recentChats, systemImage: "clock.arrow.circlepath")
                            .font(.dahliaBody)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(DahliaDesign.secondaryTextColor)
                    .background(hoveredHistory ? DahliaDesign.contentHighlightColor : .clear, in: .rect(cornerRadius: 8))
                    .onHover { hoveredHistory = $0 }
                }
            }
            .padding(.horizontal, ChatDesign.contentHorizontalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var presetSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), alignment: .leading)], alignment: .leading, spacing: 8) {
                if showsProjectOrganizationShortcut {
                    presetButton(
                        ChatProjectOrganizationShortcut.title,
                        preset: .projectOrganization,
                        isEnabled: isProjectOrganizationShortcutEnabled,
                        action: onOrganizeRecentMeetingsAndProjects
                    )
                }

                if let meetingReviewShortcutTitle {
                    presetButton(
                        meetingReviewShortcutTitle,
                        preset: .meetingReview,
                        isEnabled: isMeetingReviewShortcutEnabled,
                        action: onReviewMeeting
                    )
                }
            }
        }
    }

    private func presetButton(
        _ title: String,
        preset: Preset,
        isEnabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: "sparkles")
                .font(.dahliaBody)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .background(
            hoveredPreset == preset && isEnabled
                ? DahliaDesign.chipHoverColor
                : DahliaDesign.contentHighlightColor,
            in: .rect(cornerRadius: 8)
        )
        .onHover { hovering in
            if hovering {
                hoveredPreset = preset
            } else if hoveredPreset == preset {
                hoveredPreset = nil
            }
        }
        .disabled(!isEnabled)
    }

    private enum Preset {
        case projectOrganization
        case meetingReview
    }

    package init(
        hasRecentThreads: Bool,
        showsProjectOrganizationShortcut: Bool,
        isProjectOrganizationShortcutEnabled: Bool,
        onOrganizeRecentMeetingsAndProjects: @escaping () -> Void,
        meetingReviewShortcutTitle: String? = nil,
        isMeetingReviewShortcutEnabled: Bool,
        onReviewMeeting: @escaping () -> Void,
        onShowAll: @escaping () -> Void
    ) {
        self.hasRecentThreads = hasRecentThreads
        self.showsProjectOrganizationShortcut = showsProjectOrganizationShortcut
        self.isProjectOrganizationShortcutEnabled = isProjectOrganizationShortcutEnabled
        self.onOrganizeRecentMeetingsAndProjects = onOrganizeRecentMeetingsAndProjects
        self.meetingReviewShortcutTitle = meetingReviewShortcutTitle
        self.isMeetingReviewShortcutEnabled = isMeetingReviewShortcutEnabled
        self.onReviewMeeting = onReviewMeeting
        self.onShowAll = onShowAll
    }
}
