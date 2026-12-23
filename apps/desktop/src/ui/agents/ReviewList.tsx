import { useEffect, useState } from "react";
import { ChevronRight, Eye, ListChecks, Pencil } from "lucide-react";
import { ChatMarkdown } from "../../../../../packages/ui/src/screens/ChatMarkdown";
import type { Client } from "../../contract/api";
import { reviewPath, type ReviewDocument } from "../../contract/agent-views";
import { language, translate } from "../language";
import { latestRequest, observeWorkspace } from "../workspace-changes";
import { EditorDialog } from "../EditorDialog";

type Props = {api:Client; changes:EventTarget; id:string; name:string; scheduled?:boolean};
const item = /^- \[([ xX])\] (.+)$/;

function Checklist({body,edit}:{body:string;edit:(body:string)=>void}) {
  const lines = body.split("\n");
  const content = [];
  let start = 0;
  for (const [index,line] of lines.entries()) {
    const match = item.exec(line);
    if (!match) continue;
    if (index > start) content.push(<ChatMarkdown key={`text:${start}`} content={lines.slice(start,index).join("\n")}/>);
    const done = match[1] !== " ";
    content.push(<label className="review-item" key={index} data-done={done}>
      <input type="checkbox" checked={done} onChange={()=>{
        lines[index] = `- [${done ? " " : "x"}] ${match[2]}`;
        edit(lines.join("\n"));
      }}/><span>{match[2]}</span>
    </label>);
    start = index + 1;
  }
  if (lines.length > start) content.push(<ChatMarkdown key={`text:${start}`} content={lines.slice(start).join("\n")}/>);
  return <div className="review-items">{content}</div>;
}

export function ReviewList({api,changes,id,name,scheduled}:Props) {
  const [source,setSource] = useState<ReviewDocument>();
  const [draft,setDraft] = useState<ReviewDocument>();
  const [editing,setEditing] = useState(false);
  const [error,setError] = useState("");
  const [revision,reload] = useState(0);
  useEffect(()=>{
    const request = latestRequest();
    const load = () => request.run(()=>api.reviewDocument({id}),document=>{
      setSource(document); setError("");
    },reason=>setError(String(reason)));
    const unsubscribe = observeWorkspace(changes, change=>{
      if (change.kind === "tasks" && change.result && change.agent === id) void load();
    });
    void load();
    return ()=>{request.cancel();unsubscribe();};
  },[api,changes,id,revision]);
  if (error && !draft) return <div className="actions" role="alert">{error}<button onClick={()=>reload(value=>value+1)}>{translate("再試行")}</button></div>;
  if (!source || !scheduled && !source.version && !draft) return null;
  const open = source.body.split("\n").filter(line=>line.startsWith("- [ ] ")).length;
  const checked = source.checkpoint === undefined ? translate("初回の確認前") : translate("確認済み · {0}",
    new Date(source.checkpoint).toLocaleString(language(),{dateStyle:"medium",timeStyle:"short"}));
  const close = () => {setDraft(undefined);reload(value=>value+1);};
  return <>
    <button className="review-list" onClick={()=>{setDraft(source);setEditing(!source.body);}}>
      <ListChecks/><span><b>{translate("継続リスト")}</b><small>{checked}{source.waiting > 0 && ` · ${translate("要約待ち {0}件",source.waiting)}`}</small></span>
      <span>{source.undelivered ? translate("報告の再配信待ち") : translate("未完了 {0}件",open)}</span><ChevronRight/>
    </button>
    {draft && <EditorDialog title={translate("{0} の継続リスト",name)} submit={translate("保存")} dirty={draft.body !== source.body}
      close={close} disabled={draft.body === source.body || draft.version !== source.version} save={async()=>{
        setSource(await api.saveReviewDocument({id,body:draft.body,version:draft.version}));
        close();
      }}>
      <div className="agent-instruction-heading"><b>{reviewPath}</b>
        <button type="button" className="quiet" onClick={()=>setEditing(!editing)}>
          {editing ? <><Eye/>{translate("プレビュー")}</> : <><Pencil/>{translate("編集")}</>}
        </button>
      </div>
      {editing ? <textarea autoFocus aria-label={translate("継続リスト")} rows={12} value={draft.body}
        placeholder={translate("- [ ] 次のアクション · 担当 · 期限 · 会議名")} onChange={event=>setDraft({...draft,body:event.target.value})}/>
        : <Checklist body={draft.body} edit={body=>setDraft({...draft,body})}/>}
      {draft.version !== source.version && <p role="alert">{translate("別の変更があります。編集内容をコピーしてから開き直してください。")}</p>}
      <small>{translate("保存した変更は次のリスト更新から使われます。予定を削除してもファイルは残ります。")}</small>
    </EditorDialog>}
  </>;
}
