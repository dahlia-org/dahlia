import { useCallback, useEffect, useRef, useState } from "react";
import { Plus, X } from "lucide-react";
import type { Client } from "../../contract/api";
import type { PersonalSchedule, TaskRequests } from "../../contract/tasks";
import { ConfirmButton } from "../ConfirmButton";
import { language, requestError, translate } from "../language";
import type { AgentPlace } from "../navigation";
import { useAgentDirectory } from "./AgentDirectory";
import { useTaskPage } from "./agent-data";
import { AutomationEditor } from "./AutomationEditor";
import { scheduleLabel } from "./schedule-options";
import { Schedules } from "./Schedules";

type Props={calendarEnabled?:boolean; api:Client; changes:EventTarget; visit:(place:AgentPlace)=>void; close:()=>void};

export function AutomationList({api,changes,visit,close,calendarEnabled}:Props) {
  const dialog=useRef<HTMLDialogElement>(null);
  const {edit,roster}=useAgentDirectory();
  const {page:agents,error,retry}=useTaskPage(useCallback(()=>api.agents({}),[api]),changes);
  const [owner,select]=useState("");
  const agent=agents?.find(item=>item.id===owner);
  const personal=useTaskPage(useCallback(()=>api.personalSchedules({}),[api]),changes);
  const [editor,open]=useState<{personal?:PersonalSchedule}>();
  const [failure,fail]=useState("");
  const [saving,busy]=useState(false);
  useEffect(()=>{
    const element=dialog.current!;
    element.showModal();
    return ()=>element.close();
  },[]);
  const active=agents && !agent ? "" : owner;
  function navigate(place:AgentPlace) { close(); visit(place); }
  async function change({id,revision}:PersonalSchedule,action:TaskRequests["changePersonalSchedule"]["params"]["action"]) {
    busy(true);
    fail("");
    try { await api.changePersonalSchedule({id,revision,action}); }
    catch (reason) { fail(requestError(reason)); }
    finally { busy(false); }
  }
  return <dialog className="editor-dialog automation-list" ref={dialog} aria-label={translate("オートメーション")}
    onCancel={event=>{if (event.target===dialog.current) close();}}>
    <header className="editor-dialog-title"><h2>{translate("オートメーション")}</h2>
      <button className="icon" aria-label={translate("閉じる")} onClick={close}><X/></button></header>
    <div className="editor-fields details">
      <label>Bot<select value={active} onChange={event=>select(event.target.value)}>
        <option value="">{translate("Bot なし")}</option>
        {roster?.map(item=><option value={item.id} key={item.id}>{item.name}</option>)}
      </select></label>
      {error && <p role="alert">{error}<button onClick={retry}>{translate("再試行")}</button></p>}
      {active ? agent && <Schedules key={active} api={api} changes={changes} agent={agent} visit={navigate}
        settings={kind=>{close();edit({agent,focus:`agent.${kind}Model`});}}/> : <>
        <button className="primary" onClick={()=>open({})}><Plus/>{translate("オートメーションを作成")}</button>
        {personal.error && <p role="alert">{personal.error}<button onClick={personal.retry}>{translate("再試行")}</button></p>}
        {failure && <p role="alert">{failure}</p>}
        {personal.page?.length===0 && <small>{translate("オートメーションはありません")}</small>}
        {personal.page?.map(item=><article key={item.id} className="agent-task">
          <div className="agent-task-meta"><b>{item.at ? [item.name,new Date(item.at).toLocaleString(language())].filter(Boolean).join(" · ") : scheduleLabel(item)}</b>
            {!item.enabled ? <span>{translate("停止中")}</span> : item.due!==null && <time>{translate("次回 {0}",new Date(item.due).toLocaleString(language()))}</time>}
            {item.status!=="ready" && <span>{translate(item.status==="running" ? "実行中" : item.status==="failed" ? "失敗" : "完了")}</span>}
          </div>
          <p>{item.prompt}</p>
          <div className="actions">
            {item.thread && <button onClick={()=>navigate({page:"ai",thread:item.thread!})}>{translate("結果を開く")}</button>}
            <button disabled={saving || item.status==="running"} onClick={()=>open({personal:item})}>{translate("編集")}</button>
            {item.due!==null && <button disabled={saving} onClick={()=>void change(item,item.enabled ? "pause" : "resume")}>{translate(item.enabled ? "一時停止" : "再開")}</button>}
            <ConfirmButton label={translate("オートメーションを削除")} message={translate("このオートメーションを削除し、待機中のタスクを中止しますか？ 実行中のタスクと履歴は残ります。")}
              disabled={saving} accept={()=>void change(item,"delete")}/>
          </div>
        </article>)}
      </>}
    </div>
    {editor && <AutomationEditor calendarEnabled={calendarEnabled} api={api} changes={changes} owner="" roster={roster} {...editor}
      close={()=>open(undefined)} saved={(_,id)=>{select(id ?? "");open(undefined);}}/>}
  </dialog>;
}
