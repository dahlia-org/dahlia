import type { ReminderReview } from "../../contract/tool-review";
import { translate } from "../language-core";
import { date } from "../time";

const reminderDisclosure = "指定した日時に一度だけ、Bot のホームチャットで実行します。アプリの終了中や自動実行の停止中は再開まで待ちます。";
export function ReminderDetails({review,paused}:{review:ReminderReview;paused:boolean}) {
  if (!review.items.length) return translate("リマインダーはありません");
  return <>{review.items.map(item=><div class="review-schedule">
    <time datetime={new Date(item.at).toISOString()}>{date(item.at)}</time><pre>{item.note}</pre>
  </div>)}
    {review.action==="create" && <small>{translate(reminderDisclosure)}</small>}
    {paused && review.action==="create" && <small>{translate("自動実行は停止中です。Bot の設定から有効にできます。")}</small>}
  </>;
}
