import DahliaAI
import DahliaFoundation
import SwiftUI

/// Shows the exact frozen snapshot used for import or export, including metadata and every text file.
struct AgentPackageContents: View {
    let package: AgentPackage
    @State private var selection = "dahlia-agent.json"
    @State private var content = ""

    var body: some View {
        DisclosureGroup(L10n.agentPackageContents) {
            Picker(L10n.agentPackageContents, selection: $selection) {
                Text(verbatim: "dahlia-agent.json").tag("dahlia-agent.json")
                ForEach(package.files.keys.sorted(), id: \.self) { Text(verbatim: $0).tag($0) }
            }
            .font(.dahliaBody)
            ScrollView([.horizontal, .vertical]) {
                Text(verbatim: content).font(.dahliaSecondary.monospaced()).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 200)
            .task(id: selection) {
                let text = await package.preview(selection)
                if !Task.isCancelled { content = text }
            }
        }
    }

}
