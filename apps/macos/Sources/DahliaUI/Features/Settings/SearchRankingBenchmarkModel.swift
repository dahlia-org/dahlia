import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

private let benchmarkLogger = AppLogger(category: "SearchRankingBenchmark")

/// 実データの正解データでランキング設定を採点し、推奨する重みを提示する。
@MainActor
@Observable
package final class SearchRankingBenchmarkModel {
    package enum Phase: Equatable {
        case idle
        case generatingJudgments
        case evaluating
    }

    package private(set) var phase: Phase = .idle
    package private(set) var result: MeetingSearchBenchmarkResult?
    package private(set) var errorMessage: String?
    package private(set) var judgmentList: MeetingSearchJudgmentList?

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let database: AppDatabaseManager?
    @ObservationIgnored private let rankingPolicy: @MainActor () -> MeetingSearchRankingPolicy
    @ObservationIgnored private var runTask: Task<Void, Never>?
    /// 実行ごとの世代。取り消し済みの実行が後続の実行の状態を上書きしないようにする。
    @ObservationIgnored private var runGeneration = 0

    package init(
        database: AppDatabaseManager?,
        settings: AppSettings = AppSettings(),
        rankingPolicy: (@MainActor () -> MeetingSearchRankingPolicy)? = nil
    ) {
        self.database = database
        self.settings = settings
        self.rankingPolicy = rankingPolicy ?? { settings.meetingSearchRankingPolicy }
    }

    package var isRunning: Bool { phase != .idle }

    /// 保存済みの正解データを読み込む。ワークスペースが変わっていれば破棄する。
    package func loadStoredJudgments(workspaceID: UUID?) {
        guard let workspaceID else {
            judgmentList = nil
            return
        }
        let stored = AppPreferences.meetingSearchJudgmentList(in: settings.preferences.defaults)
        judgmentList = stored?.workspaceID == workspaceID ? stored : nil
    }

    /// 正解データを作り直してから採点する。
    package func regenerateAndRun(workspaceID: UUID?) {
        start(workspaceID: workspaceID, reusingJudgments: false)
    }

    /// 保存済みの正解データがあればそれを使って採点し直す。
    package func runWithStoredJudgments(workspaceID: UUID?) {
        start(workspaceID: workspaceID, reusingJudgments: true)
    }

    package func cancel() {
        runTask?.cancel()
        runTask = nil
        runGeneration &+= 1
        phase = .idle
    }

    /// 推奨された重みを設定に反映する。
    package func applyRecommendation(_ settings: AppSettings = AppSettings()) {
        guard let recommended = result?.recommended.policy else { return }
        settings.meetingSearchRankingPolicy = recommended
        // 反映後の得点は測り直しでしか分からないため、古い結果は残さない。
        result = nil
    }

    private func start(workspaceID: UUID?, reusingJudgments: Bool) {
        guard !isRunning else { return }
        guard let database, let workspaceID else {
            errorMessage = L10n.searchRequiresWorkspace
            return
        }
        errorMessage = nil
        result = nil
        let reusable = reusingJudgments && judgmentList?.workspaceID == workspaceID ? judgmentList : nil
        let currentPolicy = rankingPolicy()
        // 探索は数百回の検索を発行するため、書き込みキューを塞がない読み取り専用キューを使う。
        let dbQueue = database.dataStore
        phase = reusable == nil ? .generatingJudgments : .evaluating
        runGeneration &+= 1
        let generation = runGeneration
        runTask = Task { [weak self] in
            do {
                let judgments: MeetingSearchJudgmentList
                if let reusable, !reusable.isEmpty {
                    judgments = reusable
                } else {
                    judgments = try await MeetingSearchJudgmentService.generateJudgments(
                        workspaceID: workspaceID,
                        dbQueue: dbQueue
                    )
                    try Task.checkCancellation()
                    guard let self, self.runGeneration == generation else { return }
                    self.judgmentList = judgments
                    AppPreferences.storeMeetingSearchJudgmentList(judgments, in: settings.preferences.defaults)
                    self.phase = .evaluating
                }
                let benchmark = try await MeetingSearchRankingBenchmark.run(
                    judgments: judgments.judgments,
                    current: currentPolicy,
                    generatedAt: judgments.generatedAt
                ) { query, policy in
                    try await SearchQueryService.searchMeetingSidebarPage(
                        workspaceId: workspaceID,
                        query: query,
                        rankingPolicy: policy,
                        limit: MeetingSearchRankingBenchmark.cutoff,
                        dbQueue: dbQueue
                    ).items.map(\.id)
                }
                try Task.checkCancellation()
                guard let self, self.runGeneration == generation else { return }
                guard self.rankingPolicy() == currentPolicy else {
                    self.phase = .idle
                    return
                }
                self.result = benchmark
                self.phase = .idle
            } catch is CancellationError {
                guard let self, self.runGeneration == generation else { return }
                self.phase = .idle
            } catch {
                benchmarkLogger.error(
                    "Search ranking benchmark failed \(AppLogger.fields(error))"
                )
                guard let self, self.runGeneration == generation else { return }
                self.errorMessage = error.localizedDescription
                self.phase = .idle
            }
        }
    }
}
