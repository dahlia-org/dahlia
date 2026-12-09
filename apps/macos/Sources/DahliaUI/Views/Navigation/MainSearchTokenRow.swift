import DahliaFoundation
import SwiftUI

package struct MainSearchTokenRow: View {
    package let tokens: [MeetingSearchToken]
    package let projects: [FlatProjectRow]
    package let tags: [TagRecord]
    package let onRemove: (MeetingSearchToken) -> Void

    package var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(tokens) { token in
                    Button {
                        onRemove(token)
                    } label: {
                        HStack(spacing: 4) {
                            MeetingSearchTokenLabel(token: token, projects: projects, tags: tags)
                            Image(systemName: "xmark")
                                .font(.dahliaSecondary)
                        }
                    }
                    .font(.dahliaSecondary)
                    .buttonStyle(.dahlia())
                    .controlSize(.small)
                    .help(L10n.removeSearchFilter)
                }
            }
        }
        .scrollIndicators(.hidden)
    }

}
