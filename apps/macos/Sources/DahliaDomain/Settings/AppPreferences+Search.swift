import DahliaFoundation
import Foundation

package extension AppPreferences {

    // MARK: - 検索設定

    /// フィールドごとの重み。クエリ時にだけ使うため、変更しても索引の再構築は不要。
    var meetingSearchRankingWeightsJSON: String {
        get { preferences.value(for: PreferenceKeys.meetingSearchRankingWeightsJSON, default: "") }
        set { preferences.set(newValue, for: PreferenceKeys.meetingSearchRankingWeightsJSON) }
    }

    var meetingSearchRankingPolicy: MeetingSearchRankingPolicy {
        get { preferences.read { Self.meetingSearchRankingPolicy(in: $0) } }
        set { meetingSearchRankingWeightsJSON = Self.encodedMeetingSearchRankingPolicy(newValue) }
    }

    /// 未設定と不正な JSON はどちらも既定のプリセットとして扱う。
    nonisolated static func meetingSearchRankingPolicy(in defaults: PreferencesAccess) -> MeetingSearchRankingPolicy {
        guard let encoded = defaults.string(for: PreferenceKey(meetingSearchRankingWeightsUserDefaultsKey)),
              let data = encoded.data(using: .utf8),
              let policy = try? JSONDecoder().decode(MeetingSearchRankingPolicy.self, from: data)
        else {
            return .standard
        }
        return policy
    }

    nonisolated static func encodedMeetingSearchRankingPolicy(
        _ policy: MeetingSearchRankingPolicy
    ) -> String {
        let data = try? JSONEncoder().encode(policy)
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    /// ベンチマークの正解データ。再生成せずに重みを探索し直せるよう保持する。
    nonisolated static func meetingSearchJudgmentList(
        in defaults: PreferencesAccess
    ) -> MeetingSearchJudgmentList? {
        guard let data = defaults.optionalValue(for: PreferenceKey<Data>(meetingSearchJudgmentsUserDefaultsKey)) else { return nil }
        return try? JSONDecoder().decode(MeetingSearchJudgmentList.self, from: data)
    }

    nonisolated static func storeMeetingSearchJudgmentList(
        _ list: MeetingSearchJudgmentList,
        in defaults: PreferencesAccess
    ) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        defaults.set(data, for: PreferenceKey(meetingSearchJudgmentsUserDefaultsKey))
    }

}
