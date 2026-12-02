import SwiftUI

private extension DetailTab {
    var keyboardShortcut: KeyEquivalent {
        switch self {
        case .summary: "1"
        case .notes: "2"
        case .screenshots: "3"
        case .transcript: "4"
        case .canvas: "5"
        case .artifacts: "6"
        }
    }
}

/// Navigation for the content that belongs to the selected meeting.
struct DetailTabBar: View {
    @Binding var selection: DetailTab
    @ObservedObject var viewModel: CaptionViewModel
    @AppStorage("artifactsBetaEnabled") private var artifactsBetaEnabled = false

    private var isFolderOnly: Bool {
        viewModel.currentMeetingId == nil && !viewModel.isListening && !viewModel.hasDraftMeeting
    }

    var body: some View {
        UnderlineTabBar(
            tabs: DetailTab.allCases.filter { $0 != .artifacts || artifactsBetaEnabled },
            selection: $selection,
            label: \.label,
            keyboardShortcut: { $0.keyboardShortcut },
            isDisabled: isFolderOnly,
            accessibilityLabel: L10n.meetingContent
        )
        // Turning the beta off leaves its tab for the Summary.
        .onChange(of: artifactsBetaEnabled, initial: true) { _, enabled in
            if !enabled, selection == .artifacts { selection = .summary }
        }
    }
}
