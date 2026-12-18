import DahliaAI
import DahliaFoundation
import SwiftUI

struct AgentAppView: View {
    @Environment(PiApplicationServices.self) private var pi
    let id: String
    let definition: AgentViewDefinition
    @State private var process: AgentViewProcess?
    @State private var preview: URL?
    @State private var log = ""
    @State private var expanded = false
    @State private var confirming = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                if process != nil { Button(L10n.stop) { stop() } }
                Button(process == nil ? AgentViewText.launch : AgentViewText.restart) {
                    stop()
                    confirming = true
                }.disabled(confirming)
                Spacer()
                if let preview { Text(preview.absoluteString).textSelection(.enabled) }
                Button(AgentViewText.logs) { expanded.toggle() }
            }
            if confirming {
                Text(AgentViewText.warning)
                Text("views/\(definition.path)\n\(definition.command ?? "")").textSelection(.enabled)
                HStack {
                    Button(L10n.cancel) { confirming = false }
                    Button(AgentViewText.approve) {
                        confirming = false
                        failed = false
                        log = ""
                        process = AgentViewProcess()
                    }.buttonStyle(.dahlia(.primary))
                }
            }
            if failed { Text(AgentViewText.failed).foregroundStyle(.red) }
            if expanded {
                ScrollView { Text(log).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 180)
            }
            if let preview { AgentWebPreview(content: .app(preview)).id(preview) } else if process != nil { ProgressView() }
            Spacer(minLength: 0)
        }
        .padding()
        .task(id: process.map(ObjectIdentifier.init)) {
            guard let process else { return }
            do {
                let folder = try await pi.chat.viewProject(id, view: definition)
                let url = try await pi.chat.viewProcesses.start(process, project: folder, definition: definition)
                try Task.checkCancellation()
                preview = url
                while !Task.isCancelled {
                    let state = await process.status()
                    try Task.checkCancellation()
                    log = state.log
                    guard state.running else { throw CancellationError() }
                    try await Task.sleep(for: .milliseconds(500))
                }
            } catch {
                let state = await process.status()
                if !Task.isCancelled, self.process === process {
                    log = state.log
                    failed = true
                    expanded = true
                    stop()
                }
            }
            await pi.chat.viewProcesses.stop(process)
        }
        .onDisappear { stop() }
    }

    private func stop() {
        if let process { Task { await pi.chat.viewProcesses.stop(process) } }
        process = nil
        preview = nil
    }
}
