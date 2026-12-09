import SwiftUI

package struct ChatConfigurationOverlay: View {
    @Bindable var session: ChatSessionController
    @Binding var isPresented: Bool

    @State private var showsModels = false

    package var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if isPresented {
                ChatConfigurationPanel(
                    session: session,
                    showsModels: $showsModels
                )
                .dismissOnOutsideClick(perform: dismiss)
                .padding(.trailing, 16)
                .padding(.bottom, ChatDesign.controlSize + 28)
                .onExitCommand(perform: dismiss)
                .zIndex(2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .onChange(of: isPresented) { _, isPresented in
            if !isPresented {
                showsModels = false
            }
        }
    }

    private func dismiss() {
        isPresented = false
        showsModels = false
    }
}
