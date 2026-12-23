import type { MeetingSearchName } from "../contract/agent-tools";
import { language, translate, type Message } from "./language";

export const meetingAccessLabels = {
  query_meetings:"会議の検索（会議名・日時など）",
  query_projects:"プロジェクトの一覧",
  get_meetings:"会議の詳細・参加者・要約・予定の招待先（メールアドレスを含む）",
  get_meeting_transcript:"確定文字起こし",
} as const satisfies Record<MeetingSearchName,Message>;

export function meetingAccessDescription(names:readonly MeetingSearchName[]) {
  const labels = names.map(name=>translate(meetingAccessLabels[name]));
  return translate("モデルが読み取れる範囲：{0}",labels.join(language()==="ja" ? "、" : "; "));
}
