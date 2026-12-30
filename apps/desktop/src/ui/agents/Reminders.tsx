import { Bell } from "lucide-react";
import type { Reminder } from "../../contract/tasks";
import type { ReminderReview } from "../../contract/tool-review";
import { translate } from "../language";
import { date } from "../time";
import { ConfirmButton } from "../ConfirmButton";

export const reminderDisclosure = "指定した日時に一度だけ、Bot のホームチャットで実行します。アプリの終了中や自動実行の停止中は再開まで待ちます。";
export const reminderLimit = 500;

export function localTime(at:number) {
  const instant = new Date(at);
  return new Date(at-instant.getTimezoneOffset()*60000).toISOString().slice(0,16);
}

export function ReminderDetails({review,paused}:{review:ReminderReview;paused:boolean}) {
  if (!review.items.length) return translate("リマインダーはありません");
  return <>{review.items.map((item,index)=><div className="review-schedule" key={index}>
    <time dateTime={new Date(item.at).toISOString()}>{date(item.at)}</time><pre>{item.note}</pre>
  </div>)}
    {review.action==="create" && <small>{translate(reminderDisclosure)}</small>}
    {paused && review.action==="create" && <small>{translate("自動実行は停止中です。Bot の設定から有効にできます。")}</small>}
  </>;
}

type RowProps = {item:Reminder; edit:()=>void; cancel:()=>void; disabled:boolean};

export function ReminderRow({item,edit,cancel,disabled}:RowProps) {
  return <article className="agent-task reminder">
    <div className="agent-task-meta"><Bell/><b>{translate("一度だけ")}</b>
      <time dateTime={new Date(item.at).toISOString()}>{date(item.at)}</time></div>
    <p>{item.note}</p>
    <div className="actions"><button disabled={disabled} onClick={edit}>{translate("編集")}</button>
      <ConfirmButton label={translate("取り消す")} message={translate("このオートメーションを取り消しますか？")} disabled={disabled} accept={cancel}/></div>
  </article>;
}
