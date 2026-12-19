import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct AgentInboxView: View {
    package let model: AgentInboxModel
    package let inbox: AgentInboxService?
    package let onOpenAgent: (AgentRecord) -> Void
    package var headerLeadingInset: CGFloat = 0

    package var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.agentInboxDescription).foregroundStyle(.secondary)
                .padding(.horizontal, 32)
                .padding(.top, DahliaDesign.detailTopPadding)
                .padding(.bottom, 24)

            if let error = model.error {
                HStack {
                    Text(error).foregroundStyle(.red).textSelection(.enabled)
                    Spacer()
                    Button(L10n.retry) { model.retry() }
                }
                .padding(.horizontal, 32)
                .padding(.bottom, 16)
            }
            if !model.hasLoaded {
                if model.error == nil {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Spacer()
                }
            } else if model.items.isEmpty {
                ContentUnavailableView(L10n.agentInboxEmptyTitle, systemImage: "tray", description: Text(L10n.agentBotInboxEmpty))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 16) {
                        ForEach(model.items) { item in
                            AgentInboxItemView(item: item, model: model, onOpenAgent: onOpenAgent)
                                .padding(20)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.background, in: .rect(cornerRadius: 12))
                                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary) }
                                .disabled(model.isBusy)
                        }
                        if model.hasMoreItems {
                            Button(L10n.loadMore) { model.loadMoreItems() }
                        }
                    }
                    .frame(maxWidth: 800)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 32)
                    .padding(.bottom, 32)
                }
            }
        }
        .font(.dahliaBody)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .top) {
            MainDetailHeader(reservesChatControl: false, leadingInset: headerLeadingInset) {
                Label(L10n.agentBotInboxTab, systemImage: "tray").font(.dahliaBody).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
        }
        .task(id: model.observationID) {
            if let inbox { await model.observe(in: inbox) }
        }
    }
}
