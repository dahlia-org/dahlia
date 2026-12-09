import Foundation

/// ベンチマークの正解データ。1 件の検索クエリと、そのクエリで上位に来るべき meeting の組。
package struct MeetingSearchJudgment: Codable, Equatable, Sendable {
    /// 関連度。NDCG の gain に使う。
    package enum Grade: Int, Codable, Sendable {
        case related = 1
        case relevant = 2
        case exact = 3
    }

    package struct Entry: Codable, Equatable, Sendable {
        package let meetingID: UUID
        package let grade: Grade

        package init(meetingID: UUID, grade: Grade) {
            self.meetingID = meetingID
            self.grade = grade
        }
    }

    package let query: String
    package let entries: [Entry]

    package init(query: String, entries: [Entry]) {
        self.query = query
        self.entries = entries
    }
}

/// ユーザーの実データから生成した正解データ一式。
package struct MeetingSearchJudgmentList: Codable, Equatable, Sendable {
    package let workspaceID: UUID
    package let generatedAt: Date
    /// 生成時に対象とした meeting 件数。結果の信頼度を UI に示すために保持する。
    package let sampledMeetingCount: Int
    package let judgments: [MeetingSearchJudgment]

    package var isEmpty: Bool { judgments.isEmpty }

    package init(workspaceID: UUID, generatedAt: Date, sampledMeetingCount: Int, judgments: [MeetingSearchJudgment]) {
        self.workspaceID = workspaceID
        self.generatedAt = generatedAt
        self.sampledMeetingCount = sampledMeetingCount
        self.judgments = judgments
    }
}

/// 1 つのランキング設定を正解データで採点した結果。
package struct MeetingSearchRankingScore: Equatable, Sendable {
    package let policy: MeetingSearchRankingPolicy
    /// 上位 10 件の NDCG の平均。0...1。
    package let normalizedDiscountedCumulativeGain: Double
    /// 最上位の正解の逆順位の平均。0...1。
    package let meanReciprocalRank: Double
    /// 採点できたクエリ数。
    package let evaluatedQueryCount: Int

    package init(
        policy: MeetingSearchRankingPolicy,
        normalizedDiscountedCumulativeGain: Double,
        meanReciprocalRank: Double,
        evaluatedQueryCount: Int
    ) {
        self.policy = policy
        self.normalizedDiscountedCumulativeGain = normalizedDiscountedCumulativeGain
        self.meanReciprocalRank = meanReciprocalRank
        self.evaluatedQueryCount = evaluatedQueryCount
    }
}

/// プリセット 1 件分の採点結果。
package struct MeetingSearchPresetScore: Equatable, Identifiable, Sendable {
    package let preset: MeetingSearchRankingPreset
    package let score: MeetingSearchRankingScore

    package var id: String { preset.rawValue }

    package init(preset: MeetingSearchRankingPreset, score: MeetingSearchRankingScore) {
        self.preset = preset
        self.score = score
    }
}

/// ベンチマーク 1 回分の結果。
package struct MeetingSearchBenchmarkResult: Equatable, Sendable {
    /// 実行時点の設定の得点。
    package let current: MeetingSearchRankingScore
    /// 各プリセットの得点。
    package let presets: [MeetingSearchPresetScore]
    /// 探索で見つかった最良の重み。
    package let recommended: MeetingSearchRankingScore
    package let judgmentCount: Int
    package let generatedAt: Date

    /// 推奨が現在の設定より明確に良いときだけ適用を促す。
    package var recommendationImprovesCurrent: Bool {
        recommended.normalizedDiscountedCumulativeGain
            > current.normalizedDiscountedCumulativeGain + 0.001
    }

    package init(
        current: MeetingSearchRankingScore,
        presets: [MeetingSearchPresetScore],
        recommended: MeetingSearchRankingScore,
        judgmentCount: Int,
        generatedAt: Date
    ) {
        self.current = current
        self.presets = presets
        self.recommended = recommended
        self.judgmentCount = judgmentCount
        self.generatedAt = generatedAt
    }
}
