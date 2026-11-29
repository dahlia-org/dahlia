import AppKit

@MainActor
struct WorkspaceLoginURLOpener: LoginURLOpening {
    func open(_ url: URL) -> Bool {
        NSWorkspace.shared.open(url)
    }
}
