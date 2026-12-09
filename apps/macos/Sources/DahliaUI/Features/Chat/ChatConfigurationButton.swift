import DahliaFoundation
import SwiftUI

package struct ChatConfigurationButton: View {
    @Bindable var session: ChatSessionController
    package let externalPresentation: Binding<Bool>?

    @State private var isHovering = false
    @State private var isPresented = false
    @State private var showsModels = false

    package var body: some View {
        Button(action: showConfiguration) {
            Text(configurationLabel)
                .padding(.horizontal, 10)
                .frame(height: ChatDesign.controlSize)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .font(.dahliaBody)
        .foregroundStyle(DahliaDesign.secondaryTextColor)
        .lineLimit(1)
        .background(
            isHovering || presentationIsActive ? DahliaDesign.contentHighlightColor : .clear,
            in: Capsule()
        )
        .onHover { isHovering = $0 }
        .dahliaHoverHelp(label: L10n.selectModel)
        .overlay(alignment: .bottomTrailing) {
            if externalPresentation == nil, isPresented {
                ChatConfigurationPanel(
                    session: session,
                    showsModels: $showsModels
                )
                .dismissOnOutsideClick(perform: dismissConfiguration)
                .offset(
                    x: ChatDesign.controlSize,
                    y: -(ChatDesign.controlSize + ChatDesign.floatingPanelSpacing)
                )
                .zIndex(1)
            }
        }
        .onExitCommand(perform: dismissConfiguration)
        .zIndex(presentationIsActive ? 1 : 0)
    }

    private var configurationLabel: String {
        let modelName = session.composer.models.first(where: { $0.model == session.composer.selectedModelID })?.displayName
            ?? session.composer.selectedModelID
        let effortName = session.composer.effortOptions.first(where: {
            $0.reasoningEffort == session.composer.selectedEffort
        })?.displayName ?? session.composer.selectedEffort
        return [modelName, effortName]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private var presentationIsActive: Bool {
        externalPresentation?.wrappedValue ?? isPresented
    }

    private func showConfiguration() {
        if let externalPresentation {
            externalPresentation.wrappedValue.toggle()
        } else if isPresented {
            dismissConfiguration()
        } else {
            isPresented = true
        }
    }

    private func dismissConfiguration() {
        externalPresentation?.wrappedValue = false
        isPresented = false
        showsModels = false
    }
}
