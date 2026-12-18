import DahliaDomain
import DahliaFoundation
import SwiftUI

private extension DetailTab {
    var keyboardShortcut: KeyEquivalent {
        switch self {
        case .summary: "1"
        case .notes: "2"
        case .screenshots: "3"
        case .transcript: "4"
        case .canvas: "5"
        }
    }
}

/// Navigation for the content that belongs to the selected meeting.
package struct DetailTabBar: View {
    @Binding var selection: DetailTab
    @Bindable var viewModel: RecordingStore

    private var isFolderOnly: Bool {
        viewModel.details.currentMeetingId == nil && !viewModel.isListening && !viewModel.details.hasDraftMeeting
    }

    package var body: some View {
        UnderlineTabBar(
            tabs: DetailTab.allCases,
            selection: $selection,
            label: \.label,
            keyboardShortcut: { $0.keyboardShortcut },
            isDisabled: isFolderOnly,
            accessibilityLabel: L10n.meetingContent
        )
    }
}
