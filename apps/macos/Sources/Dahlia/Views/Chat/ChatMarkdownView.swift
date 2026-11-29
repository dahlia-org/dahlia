import SwiftUI

struct ChatMarkdownView: View {
    let markdown: String
    let isStreaming: Bool

    @State private var projectionModel: ChatMarkdownProjectionModel

    init(
        markdown: String,
        isStreaming: Bool = false
    ) {
        self.markdown = markdown
        self.isStreaming = isStreaming
        _projectionModel = State(initialValue: ChatMarkdownProjectionModel())
    }

    var body: some View {
        Group {
            if let displayBlocks = projectionModel.displayBlocks {
                ChatMarkdownProjectionView(blocks: displayBlocks)
            } else {
                Text(markdown)
                    .textSelection(.enabled)
            }
        }
        .transaction { transaction in
            transaction.animation = nil
        }
        .onChange(
            of: ChatMarkdownInput(markdown: markdown, isStreaming: isStreaming),
            initial: true
        ) { _, input in
            MainActorHangMonitor.shared.mark(.chat)
            projectionModel.submit(input)
        }
        .onDisappear(perform: projectionModel.cancel)
    }
}
