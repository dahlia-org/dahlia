import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

// MARK: - Topics

package struct SummaryExplainer: View {
    package var body: some View {
        ExplainerLead(L10n.howItWorksSummaryLead)

        ExplainerDiagram {
            HStack(spacing: 8) {
                VStack(spacing: 8) {
                    ExplainerStageLabel(L10n.howItWorksSummaryStageCapture)
                    VStack(spacing: 6) {
                        ExplainerNode(systemImage: "mic", title: L10n.microphone, caption: L10n.howItWorksSummaryMicCaption, tint: .blue)
                        ExplainerNode(
                            systemImage: "speaker.wave.2",
                            title: L10n.systemAudio,
                            caption: L10n.howItWorksSummarySystemAudioCaption,
                            tint: .blue
                        )
                    }
                    ExplainerNode(
                        systemImage: "camera.viewfinder",
                        title: L10n.screenshots,
                        caption: L10n.howItWorksSummaryScreenshotCaption,
                        tint: .orange
                    )
                    ExplainerNode(
                        systemImage: "note.text",
                        title: L10n.howItWorksSummaryContext,
                        caption: L10n.howItWorksSummaryContextCaption,
                        tint: .gray
                    )
                }
                VStack(spacing: 8) {
                    ExplainerStageLabel(" ")
                    ExplainerArrow().frame(maxHeight: .infinity)
                    ExplainerArrow().frame(height: 64)
                    ExplainerArrow().frame(height: 64)
                }
                VStack(spacing: 8) {
                    ExplainerStageLabel(L10n.howItWorksSummaryStagePrepare)
                    ExplainerNode(
                        systemImage: "waveform",
                        title: L10n.howItWorksSummaryTranscription,
                        caption: L10n.howItWorksSummaryTranscriptionCaption,
                        tint: .blue
                    )
                    .frame(maxHeight: .infinity)
                    ExplainerNode(
                        systemImage: "line.3.horizontal.decrease.circle",
                        title: L10n.howItWorksSummarySelection,
                        caption: L10n.howItWorksSummarySelectionCaption,
                        tint: .orange
                    )
                    ExplainerNode(
                        systemImage: "arrow.right.circle",
                        title: L10n.howItWorksSummaryAsIs,
                        caption: L10n.howItWorksSummaryAsIsCaption,
                        tint: .gray
                    )
                }
                ExplainerArrow()
                VStack(spacing: 8) {
                    ExplainerStageLabel(L10n.howItWorksSummaryStageGenerate)
                    Spacer(minLength: 0)
                    ExplainerNode(systemImage: "sparkles", title: L10n.howItWorksSummaryAI, caption: L10n.howItWorksSummaryAICaption, tint: .purple)
                    ExplainerArrow(axis: .vertical)
                    ExplainerNode(systemImage: "doc.text", title: L10n.summary, caption: L10n.howItWorksSummaryResultCaption, tint: .green)
                    Spacer(minLength: 0)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }

        ExplainerSection(title: L10n.howItWorksSummarySelectionTitle) {
            VStack(spacing: 6) {
                ExplainerFunnelStep(number: 1, text: L10n.howItWorksSummarySelectionCapture, widthFraction: 1)
                ExplainerFunnelStep(
                    number: 2,
                    text: L10n.howItWorksSummarySelectionCandidates(SummaryScreenshotSelection.candidateLimit),
                    widthFraction: 0.85
                )
                ExplainerFunnelStep(
                    number: 3,
                    text: L10n.howItWorksSummarySelectionModel(SummaryScreenshotSelection.limit),
                    widthFraction: 0.7
                )
                ExplainerArrow(axis: .vertical)
                ExplainerNode(systemImage: "sparkles", title: L10n.howItWorksSummaryAI, tint: .purple)
                    .frame(maxWidth: 200)
            }
            .frame(maxWidth: .infinity)
            ExplainerNote(L10n.howItWorksSummarySelectionFallback)
        }
    }
}

package struct ProvidersExplainer: View {
    package struct Provider: Identifiable {
        package let name: String
        package let caption: String
        package let systemImage: String
        package let capabilities: Set<Capability>
        package var id: String { name }

    }

    package enum Capability: CaseIterable {
        case model
        case mcp
        case calendar
        case storage
        case tracing

        package var title: String {
            switch self {
            case .model: L10n.howItWorksProvidersModel
            case .mcp: L10n.mcp
            case .calendar: L10n.howItWorksProvidersCalendar
            case .storage: L10n.howItWorksProvidersStorage
            case .tracing: L10n.agentProviderTracing
            }
        }

        package var systemImage: String {
            switch self {
            case .model: "sparkles"
            case .mcp: "point.3.connected.trianglepath.dotted"
            case .calendar: "calendar"
            case .storage: "externaldrive"
            case .tracing: "waveform.path.ecg"
            }
        }

        package var usage: String {
            switch self {
            case .model: L10n.howItWorksProvidersModelUsage
            case .mcp: L10n.howItWorksProvidersMCPUsage
            case .calendar: L10n.howItWorksProvidersCalendarUsage
            case .storage: L10n.howItWorksProvidersStorageUsage
            case .tracing: L10n.howItWorksProvidersTracingUsage
            }
        }

        package var tint: Color {
            switch self {
            case .model: .purple
            case .mcp: .orange
            case .calendar: .red
            case .storage: .teal
            case .tracing: .indigo
            }
        }
    }

    private var providers: [Provider] {
        [
            Provider(
                name: "Databricks",
                caption: L10n.howItWorksProvidersDatabricksCaption,
                systemImage: "server.rack",
                capabilities: [.model, .mcp, .calendar, .storage, .tracing]
            ),
            Provider(name: "Google", caption: L10n.howItWorksProvidersGoogleCaption, systemImage: "globe", capabilities: [.calendar, .storage]),
            Provider(name: "ChatGPT · Anthropic", caption: L10n.howItWorksProvidersSubscriptionCaption, systemImage: "key", capabilities: [.model]),
        ]
    }

    package var body: some View {
        ExplainerLead(L10n.howItWorksProvidersLead)

        ExplainerDiagram {
            HStack(alignment: .center, spacing: 10) {
                VStack(spacing: 8) {
                    ExplainerStageLabel(L10n.howItWorksProvidersTopic)
                    ForEach(providers) { provider in
                        HStack(spacing: 8) {
                            ExplainerNode(systemImage: provider.systemImage, title: provider.name, caption: provider.caption, tint: .blue)
                                .frame(width: 190)
                            HStack(spacing: 4) {
                                ForEach(Capability.allCases, id: \.self) { capability in
                                    ExplainerCapabilityDot(
                                        capability.systemImage,
                                        tint: capability.tint,
                                        isOn: provider.capabilities.contains(capability)
                                    )
                                    .help(capability.title)
                                }
                            }
                        }
                    }
                }
                ExplainerArrow()
                VStack(spacing: 8) {
                    ExplainerStageLabel(L10n.howItWorksProvidersUsageTitle)
                    ForEach(Capability.allCases, id: \.self) { capability in
                        ExplainerNode(systemImage: capability.systemImage, title: capability.title, caption: capability.usage, tint: capability.tint)
                    }
                }
            }
        }

        ExplainerSection(title: L10n.howItWorksProvidersWhereTitle) {
            ExplainerBody(L10n.howItWorksProvidersWhereBody)
            ExplainerNote(L10n.howItWorksProvidersSubscriptionNote)
        }
    }
}

package struct AgentsExplainer: View {
    package var body: some View {
        ExplainerLead(L10n.howItWorksAgentsLead)

        ExplainerDiagram {
            HStack(spacing: 8) {
                VStack(spacing: 6) {
                    ExplainerStageLabel(L10n.howItWorksAgentsSources)
                    ExplainerNode(
                        systemImage: "envelope",
                        title: L10n.howItWorksAgentsConnectors,
                        caption: L10n.howItWorksAgentsConnectorsCaption,
                        tint: .orange
                    )
                    ExplainerNode(
                        systemImage: "calendar",
                        title: L10n.howItWorksProvidersCalendar,
                        caption: L10n.howItWorksAgentsCalendarCaption,
                        tint: .red
                    )
                    ExplainerNode(systemImage: "waveform", title: L10n.meetings, tint: .teal)
                    ExplainerNode(systemImage: "bell", title: L10n.howItWorksAgentsReminders, tint: .indigo)
                    ExplainerNode(
                        systemImage: "arrowshape.turn.up.left",
                        title: L10n.howItWorksAgentsAnswers,
                        caption: L10n.howItWorksAgentsAnswersCaption,
                        tint: .green
                    )
                }
                ExplainerArrow()
                VStack(spacing: 8) {
                    ExplainerStageLabel(" ")
                    ExplainerNode(systemImage: "tray.full", title: L10n.agentBotInboxTab, caption: L10n.howItWorksAgentsInboxCaption, tint: .blue)
                }
                ExplainerArrow()
                VStack(spacing: 8) {
                    ExplainerStageLabel(" ")
                    ExplainerNode(
                        systemImage: "person.crop.circle.badge.checkmark",
                        title: L10n.agentBots,
                        caption: L10n.howItWorksAgentsAgentCaption,
                        tint: .purple
                    )
                }
                VStack(spacing: 6) {
                    ExplainerStageLabel(" ")
                    ExplainerArrow(label: L10n.howItWorksAgentsDelegate)
                    ExplainerArrow(direction: .backward, label: L10n.howItWorksAgentsResult)
                    Spacer().frame(height: 24)
                    ExplainerArrow(label: L10n.howItWorksAgentsAsk)
                }
                VStack(spacing: 8) {
                    ExplainerStageLabel(" ")
                    ExplainerNode(systemImage: "checklist", title: L10n.agentBotTasks, caption: L10n.howItWorksAgentsTaskCaption, tint: .teal)
                    ExplainerNode(
                        systemImage: "person.fill.questionmark",
                        title: L10n.agentBotInbox,
                        caption: L10n.howItWorksAgentsConfirmationCaption,
                        tint: .green
                    )
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }

        ExplainerSection(title: L10n.howItWorksAgentsRoutingTitle) {
            ExplainerDiagram {
                HStack(spacing: 12) {
                    ExplainerNode(
                        systemImage: "arrow.triangle.branch",
                        title: L10n.howItWorksAgentsAgentThread,
                        caption: L10n.howItWorksAgentsAgentThreadCaption,
                        tint: .purple
                    )
                    ExplainerArrow(label: L10n.howItWorksAgentsDelegate)
                    VStack(spacing: 6) {
                        ExplainerNode(
                            systemImage: "bubble.left.and.text.bubble.right",
                            title: L10n.howItWorksAgentsWorkThread,
                            caption: L10n.howItWorksAgentsWorkThreadCaption,
                            tint: .teal
                        )
                        ExplainerNode(systemImage: "bubble.left.and.text.bubble.right", title: L10n.howItWorksAgentsWorkThread, tint: .teal)
                            .opacity(0.6)
                    }
                }
            }
            ExplainerBody(L10n.howItWorksAgentsRoutingBody)
        }

        ExplainerSection(title: L10n.agentBotTasks) {
            ExplainerDiagram {
                HStack(spacing: 8) {
                    ExplainerChip(L10n.agentBotTaskStatus("active"), tint: .blue)
                    ExplainerArrow()
                    VStack(alignment: .leading, spacing: 6) {
                        ExplainerChip(L10n.agentBotTaskStatus("done"), tint: .green)
                        ExplainerChip(L10n.agentBotTaskStatus("dismissed"), tint: .gray)
                    }
                }
            }
            ExplainerBody(L10n.howItWorksAgentsTasksBody)
        }

        ExplainerSection(title: L10n.agentBotInbox) {
            ExplainerDiagram {
                HStack(spacing: 8) {
                    ExplainerChip(L10n.agentBotKindQuestion, tint: .green)
                    ExplainerChip(L10n.agentBotKindReport, tint: .green)
                    ExplainerChip(L10n.agentBotKindSuggestion, tint: .green)
                    ExplainerArrow()
                    ExplainerChip(L10n.agentBotAnswerSend, tint: .blue)
                    ExplainerChip(L10n.agentBotAccept, tint: .blue)
                    ExplainerChip(L10n.agentBotDismiss, tint: .blue)
                    ExplainerChip(L10n.agentBotSeen, tint: .blue)
                }
            }
            ExplainerBody(L10n.howItWorksAgentsConfirmationBody)
            ExplainerNote(L10n.howItWorksAgentsNote)
        }
    }
}

// What each way the AI runs can use. Keep the matrix aligned with
// `PiExecutionProfile`, `ChatSessionEngine`'s launch arguments, and `dahlia.ts`'s tool policy.
