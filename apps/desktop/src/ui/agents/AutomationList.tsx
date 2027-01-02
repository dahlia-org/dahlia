import { createSignal, createEffect, Show } from "solid-js";
import { Plus, X } from "@lucide/solid";
import type { AutomationAPI } from "./automation-api";
import type { PersonalSchedule, TaskRequests } from "../../contract/tasks";
import { Confirm } from "../ConfirmButton";
import { language, requestError, translate } from "../language-core";
import type { AgentPlace } from "../navigation";
import { createWorkspaceQuery } from "../workspace-query";
import type { AgentDirectory } from "./agent-queries";
import { AutomationEditor } from "./AutomationEditor";
import { scheduleLabel } from "./schedule-options";
import { Schedules } from "./Schedules";

type Props={roster:AgentDirectory["roster"];settings:(id:string)=>void;calendarEnabled?:boolean; api:AutomationAPI; changes:EventTarget; visit:(place:AgentPlace)=>void; close:()=>void};

export function AutomationList(props:Props) {
  const {api,changes,visit,close}=props;
  let dialog!:HTMLDialogElement;
  const agents=props.roster;
  agents.watch();
  const [owner,select]=createSignal("");
  const active=()=>agents.data()?.some(item=>item.id===owner()) ? owner() : "";
  const personal=createWorkspaceQuery(changes,()=>api.personalSchedules({}),event=>event.kind==="tasks" && !event.agent);
  personal.watch(()=>!active());
  const [editor,open]=createSignal<{personal?:PersonalSchedule}>();
  const [failure,fail]=createSignal("");
  const [saving,busy]=createSignal(false);
  createEffect(()=>true,()=>{
    const element=dialog;
    element.showModal();
    return ()=>element.close();
  });
  function navigate(place:AgentPlace) { close(); visit(place); }
  async function change({id,revision}:PersonalSchedule,action:TaskRequests["changePersonalSchedule"]["params"]["action"]) {
    if (saving()) return;
    busy(true);
    fail("");
    try { await api.changePersonalSchedule({id,revision,action}); }
    catch (reason) { fail(requestError(reason)); }
    finally { busy(false); }
  }
  return <dialog class="editor-dialog automation-list" ref={dialog} aria-label={translate("オートメーション")}
    onCancel={event=>{if (event.target===dialog) close();}}>
    <header class="editor-dialog-title"><h2>{translate("オートメーション")}</h2>
      <button class="icon" aria-label={translate("閉じる")} onClick={close}><X/></button></header>
    <div class="editor-fields details">
      <label>Bot<select value={active()} onChange={event=>select(event.currentTarget.value)}>
        <option value="">{translate("Bot なし")}</option>
        {agents.data()?.map(item=><option value={item.id}>{item.name}</option>)}
      </select></label>
      {agents.error() && <p role="alert">{agents.error()}<button onClick={agents.refresh}>{translate("再試行")}</button></p>}
      <Show when={active()} keyed>{id=><Schedules api={api} changes={changes} id={id} roster={agents.data()!} visit={navigate}
        settings={()=>{close();props.settings(id);}}/>}</Show>
      <Show when={!active()}>
        <button class="primary" onClick={()=>open({})}><Plus/>{translate("オートメーションを作成")}</button>
        {personal.error() && <p role="alert">{personal.error()}<button onClick={personal.refresh}>{translate("再試行")}</button></p>}
        {failure() && <p role="alert">{failure()}</p>}
        {personal.data()?.length===0 && <small>{translate("オートメーションはありません")}</small>}
        {personal.data()?.map(item=><article class="agent-task">
          <div class="agent-task-meta"><b>{item.at ? [item.name,new Date(item.at).toLocaleString(language())].filter(Boolean).join(" · ") : scheduleLabel(item)}</b>
            {!item.enabled ? <span>{translate("停止中")}</span> : item.due!==null && <time>{translate("次回 {0}",new Date(item.due).toLocaleString(language()))}</time>}
            {item.status!=="ready" && <span>{translate(item.status==="running" ? "実行中" : item.status==="failed" ? "失敗" : "完了")}</span>}
          </div>
          <p>{item.prompt}</p>
          <div class="actions">
            {item.thread && <button onClick={()=>navigate({page:"ai",thread:item.thread!})}>{translate("結果を開く")}</button>}
            <button disabled={saving() || item.status==="running"} onClick={()=>open({personal:item})}>{translate("編集")}</button>
            {item.due!==null && <button disabled={saving()} onClick={()=>void change(item,item.enabled ? "pause" : "resume")}>{translate(item.enabled ? "一時停止" : "再開")}</button>}
            <Confirm label={translate("オートメーションを削除")} message={translate("このオートメーションを削除し、待機中のタスクを中止しますか？ 実行中のタスクと履歴は残ります。")}
              disabled={saving()} run={()=>void change(item,"delete")}/>
          </div>
        </article>)}
      </Show>
    </div>
    {editor() && <AutomationEditor calendarEnabled={props.calendarEnabled} api={api} changes={changes} owner="" roster={agents.data()} {...editor()}
      close={()=>open(undefined)} saved={(_,id)=>{select(id ?? "");open(undefined);}}/>}
  </dialog>;
}
