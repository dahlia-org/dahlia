import DahliaAI
import Observation

/// The app-owned Pi graph passed to UI hosts. Construction and shutdown belong to AppContainer.
@MainActor
@Observable
package final class PiApplicationServices {
    package let runtime: PiRuntimeService
    package let chat: ChatSessionEngine

    package init(runtime: PiRuntimeService, chat: ChatSessionEngine) {
        self.runtime = runtime
        self.chat = chat
    }
}
