import SwiftUI

struct ChatMarkdownProjectionView: View {
    let blocks: [ChatMarkdownRenderedBlock]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            groupViews
        }
    }

    private var groupViews: some View {
        let groups = ChatMarkdownRenderedGroup.build(from: blocks)
        return ForEach(groups.indices, id: \.self) { index in
            switch groups[index] {
            case let .text(blocks):
                ChatMarkdownTextView(blocks: blocks)
            case let .code(language, text):
                ChatMarkdownCodeBlockView(language: language, text: text)
            }
        }
    }

}
