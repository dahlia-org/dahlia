import { useState } from "react";
import { Bell } from "lucide-react";
import type { Client } from "../../contract/api";
import type { Agent } from "../../contract/assistant";
import type { Reminder } from "../../contract/tasks";
import type { ReminderReview } from "../../contract/tool-review";
import { translate } from "../language";
import { date } from "../time";
import { ConfirmButton } from "../ConfirmButton";
import { EditorDialog } from "../EditorDialog";

const disclosure = "指定した日時に一度だけ、依頼内容と役割をモデルに送り、結果を受信箱に届けます。アプリの終了中や自動実行の停止中は再開まで待ちます。";

function localTime(at:number) {
  const instant = new Date(at);
  return new Date(at-instant.getTimezoneOffset()*60000).toISOString().slice(0,16);
}

type Props = {api:Client; agent:Agent; initial?:Reminder; close:()=>void};

export function ReminderEditor({api,agent,initial,close}:Props) {
  const [start] = useState(()=>localTime(initial?.at ?? Date.now()+3600000));
  const [when,setWhen] = useState(start);
  const [note,setNote] = useState(initial?.note ?? "");
  const dirty = when!==start || note!==(initial?.note ?? "");
  const at = initial && when===start ? initial.at : Date.parse(when);
  const valid = Number.isFinite(at) && at>Date.now() && localTime(at)===when;
  const length = Array.from(note).length;
  async function save() {
    if (at<=Date.now()) throw new Error(translate("これからの日時を指定してください。"));
    await api.saveReminder({agent:agent.id,replace:initial?.id,at,note});
    close();
  }
  return <EditorDialog title={initial ? translate("リマインダーを編集") : translate("リマインダーを追加")}
    submit={initial ? translate("保存") : translate("リマインダーを追加")} dirty={dirty} close={close} save={save}
    disabled={!dirty || !valid || !note.trim() || length>500}>
    <b>{agent.name}</b>
    <label>{translate("実行日時")}<input required type="datetime-local" value={when} onChange={event=>setWhen(event.target.value)}/></label>
    {!valid ? <small role="alert">{translate("これからの日時を指定してください。")}</small>
      : <small>{translate("日時は {0} で指定します。移動しても実行時刻は変わりません。",Intl.DateTimeFormat().resolvedOptions().timeZone)}</small>}
    <label>{translate("依頼内容")}<textarea autoFocus required rows={4} value={note} onChange={event=>setNote(event.target.value)}/></label>
    <small className="reminder-length" role={length>500 ? "alert" : undefined}>{length} / 500</small>
    <small>{translate(disclosure)}</small>
  </EditorDialog>;
}

export function ReminderDetails({review,paused}:{review:ReminderReview;paused:boolean}) {
  if (!review.items.length) return translate("リマインダーはありません");
  return <>{review.items.map((item,index)=><div className="review-schedule" key={index}>
    <time dateTime={new Date(item.at).toISOString()}>{date(item.at)}</time><pre>{item.note}</pre>
  </div>)}
    {review.action==="create" && <small>{translate(disclosure)}</small>}
    {paused && review.action==="create" && <small>{translate("自動実行は停止中です。Agent の設定から有効にできます。")}</small>}
  </>;
}

type RowProps = {item:Reminder; edit:()=>void; cancel:()=>void; disabled:boolean};

export function ReminderRow({item,edit,cancel,disabled}:RowProps) {
  return <article className="agent-task reminder">
    <div className="agent-task-meta"><Bell/><b>{translate("一度だけ")}</b>
      <time dateTime={new Date(item.at).toISOString()}>{date(item.at)}</time></div>
    <p>{item.note}</p>
    <div className="actions"><button disabled={disabled} onClick={edit}>{translate("編集")}</button>
      <ConfirmButton label={translate("取り消す")} message={translate("このリマインダーを取り消しますか？")} disabled={disabled} accept={cancel}/></div>
  </article>;
}
