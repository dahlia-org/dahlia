import { createSignal, Show } from "solid-js";
import { ChevronRight, Eye, ListChecks, Pencil } from "@lucide/solid";
import { ChatMarkdown } from "../../../lib/screens/ChatMarkdown";
import type { AutomationAPI } from "./automation-api";
import { reviewPath, type ReviewDocument } from "../../contract/agent-views";
import { language, translate } from "../language-core";
import { createWorkspaceQuery } from "../workspace-query";
import { EditorDialog } from "../EditorDialog";

type Props = {api:AutomationAPI; changes:EventTarget; id:string; name:string; scheduled?:boolean};
const item = /^- \[([ xX])\] (.+)$/;

function Checklist({body,edit}:{body:string;edit:(body:string)=>void}) {
  const lines = body.split("\n");
  const content = [];
  let start = 0;
  for (const [index,line] of lines.entries()) {
    const match = item.exec(line);
    if (!match) continue;
    if (index > start) content.push(<ChatMarkdown content={lines.slice(start,index).join("\n")}/>);
    const done = match[1] !== " ";
    content.push(<label class="review-item" data-done={done}>
      <input type="checkbox" checked={done} onInput={()=>{
        lines[index] = `- [${done ? " " : "x"}] ${match[2]}`;
        edit(lines.join("\n"));
      }}/><span>{match[2]}</span>
    </label>);
    start = index + 1;
  }
  if (lines.length > start) content.push(<ChatMarkdown content={lines.slice(start).join("\n")}/>);
  return <div class="review-items">{content}</div>;
}

export function ReviewList(props:Props) {
  const {api,changes,id}=props;
  const [draft,setDraft] = createSignal<ReviewDocument>();
  const [editing,setEditing] = createSignal(false);
  const query=createWorkspaceQuery(changes,()=>api.reviewDocument({id}),event=>event.kind==="tasks" && !!event.result && event.agent===id);
  query.watch();
  const {data:source,error,refresh}=query;
  const open = ()=>source()!.body.split("\n").filter(line=>line.startsWith("- [ ] ")).length;
  const checked = ()=>source()!.checkpoint === undefined ? translate("初回の確認前") : translate("確認済み · {0}",
    new Date(source()!.checkpoint!).toLocaleString(language(),{dateStyle:"medium",timeStyle:"short"}));
  const close = () => {setDraft(undefined);refresh();};
  return <>
    {error() && <div role="alert">{error()}<button onClick={refresh}>{translate("再試行")}</button></div>}
    <Show when={source() && (props.scheduled || source()?.version || draft())}>
    <button class="review-list" onClick={()=>{setDraft(source());setEditing(!source()!.body);}}>
      <ListChecks/><span><b>{translate("継続リスト")}</b><small>{checked()}{source()!.waiting > 0 && ` · ${translate("要約待ち {0}件",source()!.waiting)}`}</small></span>
      <span>{source()!.undelivered ? translate("報告の再配信待ち") : translate("未完了 {0}件",open())}</span><ChevronRight/>
    </button>
    {draft() && <EditorDialog title={translate("{0} の継続リスト",props.name)} submit={translate("保存")} dirty={draft()!.body !== source()!.body}
      close={close} disabled={draft()!.body === source()!.body || draft()!.version !== source()!.version} save={async()=>{
        await api.saveReviewDocument({id,body:draft()!.body,version:draft()!.version});
        close();
      }}>
      <div class="agent-instruction-heading"><b>{reviewPath}</b>
        <button type="button" class="quiet" onClick={()=>setEditing(!editing())}>
          {editing() ? <><Eye/>{translate("プレビュー")}</> : <><Pencil/>{translate("編集")}</>}
        </button>
      </div>
      {editing() ? <textarea autofocus aria-label={translate("継続リスト")} rows={12} value={draft()!.body}
        placeholder={translate("- [ ] 次のアクション · 担当 · 期限 · 会議名")} onInput={event=>setDraft({...draft()!,body:event.currentTarget.value})}/>
        : Checklist({body:draft()!.body,edit:body=>setDraft({...draft()!,body})})}
      {draft()!.version !== source()!.version && <p role="alert">{translate("別の変更があります。編集内容をコピーしてから開き直してください。")}</p>}
      <small>{translate("保存した変更は次のリスト更新から使われます。オートメーションを削除してもファイルは残ります。")}</small>
    </EditorDialog>}
    </Show>
  </>;
}
