import { useCallback, useEffect, useRef, useState } from "react";
import { Square, X } from "lucide-react";
import type { Client } from "../../../contract/api";
import type { IntakeHistory, IntakeSource } from "../../../contract/intake";
import { requestError, translate } from "../../language";
import { useTaskPage } from "../agent-data";
import { useDestinationLabel } from "../../model-catalog";
import { resultLabel, runTime } from "./labels";
import { IntakeIcon } from "./IntakeIcon";
import { IntakeTools } from "./IntakeTools";

type Props={api:Client; changes:EventTarget; source:IntakeSource; name:string; close:()=>void; stop:()=>void; busy:boolean; failure:string};

function IntakeRunRow({api,source,run}:Pick<Props,"api"|"source"> & {run:IntakeHistory}) {
  const modelLabel=useDestinationLabel();
  const [open,expand]=useState(false);
  return <details className="intake-run" onToggle={event=>{
    if (event.target===event.currentTarget) expand(event.currentTarget.open);
  }}>
    <summary><time>{runTime(run.started)}</time><span data-result={run.status}>{resultLabel(run)}</span></summary>
    {open && <>
      <small>{modelLabel(run.destination)}</small>
      {run.response && <p dir="auto">{run.response}</p>}
      {run.finished!==null && run.status!=="success" && run.status!=="disconnected" && <small>{translate("取得位置は変えず、次回も同じ範囲から確認します。")}</small>}
      <details className="intake-preview"><summary>{translate("モデルへの依頼を確認")}</summary><p lang="en">{run.prompt}</p></details>
      {run.toolCount>0 && <IntakeTools key={`${run.toolCount}:${run.detailsCount}`} api={api} run={run} agent={source.agent} id={source.id}/>}
    </>}
  </details>;
}

export function IntakeLog({api,changes,source,name,close,stop,busy,failure}:Props) {
  const dialog=useRef<HTMLDialogElement>(null);
  const [before,setBefore]=useState<string>();
  const {agent,id}=source;
  const load=useCallback(()=>api.intakeHistory({agent,id,before}),[api,agent,id,before]);
  const {page,error,retry}=useTaskPage(load,changes,agent);
  const title=translate("取り込み: {0}",source.rule.name);
  useEffect(()=>{
    const element=dialog.current!;
    element.showModal();
    return ()=>element.close();
  },[]);
  return <dialog ref={dialog} className="editor-dialog intake-log" aria-label={title} onCancel={event=>{if (event.target===event.currentTarget) close();}}
    onClick={event=>{if (event.target===event.currentTarget) close();}}>
    <div className="editor-dialog-title">
      <div><small>{name}</small><h2><IntakeIcon service={source.connection.service}/>{title}</h2></div>
      {source.last?.status==="running" && <button disabled={busy} onClick={stop}><Square/>{translate("今回のみ停止")}</button>}
      <button className="quiet" onClick={close} aria-label={translate("閉じる")}><X/></button>
    </div>
    <div className="editor-fields" key={before}>
      {failure && <p role="alert">{failure}</p>}
      <small>{translate("取り込みのたびに新しいセッションを開始します。過去の実行ログや会話履歴は送りません。")}</small>
      {error ? <p role="alert">{requestError(error)}<button onClick={retry}>{translate("再試行")}</button></p>
        : !page ? <p role="status">{translate("読み込み中…")}</p> : !page.length ? <p>{translate("取り込み履歴はありません。")}</p>
        : page.map(run=><IntakeRunRow key={run.id} api={api} source={source} run={run}/>)}
      <div className="actions">
        {before && <button onClick={()=>setBefore(undefined)}>{translate("最新の取り込み")}</button>}
        {page?.length===20 && <button onClick={()=>setBefore(page.at(-1)!.id)}>{translate("以前の取り込み")}</button>}
      </div>
    </div>
  </dialog>;
}
