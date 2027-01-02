import { createSignal, createEffect, untrack } from "solid-js";
import { Square, X } from "@lucide/solid";
import type { AutomationAPI, DestinationLabel } from "../automation-api";
import type { IntakeHistory, IntakeSource } from "../../../contract/intake";
import { translate } from "../../language-core";
import { watchAgentQuery } from "../agent-queries";
import { resultLabel, runTime } from "./labels";
import { IntakeIcon } from "./IntakeIcon";
import { IntakeTools } from "./IntakeTools";

type Props={label:DestinationLabel;api:AutomationAPI; changes:EventTarget; source:IntakeSource; name:string; close:()=>void; stop:()=>void; busy:boolean; failure:string};

function IntakeRunRow({api,agent,id,run,label}:Pick<Props,"api"|"label"> & {agent:string;id:string;run:IntakeHistory}) {
  const [open,expand]=createSignal(false);
  return <details class="intake-run" onToggle={event=>{
    if (event.target===event.currentTarget) expand(event.currentTarget.open);
  }}>
    <summary><time>{runTime(run.started)}</time><span data-result={run.status}>{resultLabel(run)}</span></summary>
    {open() && <>
      <small>{label(run.destination)}</small>
      {run.response && <p dir="auto">{run.response}</p>}
      {run.finished!==null && run.status!=="success" && run.status!=="disconnected" && <small>{translate("取得位置は変えず、次回も同じ範囲から確認します。")}</small>}
      <details class="intake-preview"><summary>{translate("モデルへの依頼を確認")}</summary><p lang="en">{run.prompt}</p></details>
      {run.toolCount>0 && <IntakeTools api={api} run={run} agent={agent} id={id}/>}
    </>}
  </details>;
}

export function IntakeLog(props:Props) {
  const {api,changes,close,stop}=props;
  let dialog!:HTMLDialogElement;
  const [before,setBefore]=createSignal<string>();
  const {agent,id}=untrack(()=>props.source);
  const {data:page,error,refresh:retry}=watchAgentQuery(changes,agent,()=>api.intakeHistory({agent,id,before:before()}));
  createEffect(before,retry);
  const title=()=>translate("取り込み: {0}",props.source.rule.name);
  createEffect(()=>true,()=>{
    const element=dialog;
    element.showModal();
    return ()=>element.close();
  });
  return <dialog ref={dialog} class="editor-dialog intake-log" aria-label={title()} onCancel={event=>{if (event.target===event.currentTarget) close();}}
    onClick={event=>{if (event.target===event.currentTarget) close();}}>
    <div class="editor-dialog-title">
      <div><small>{props.name}</small><h2><IntakeIcon service={props.source.connection.service}/>{title()}</h2></div>
      {props.source.last?.status==="running" && <button disabled={props.busy} onClick={stop}><Square/>{translate("今回のみ停止")}</button>}
      <button class="quiet" onClick={close} aria-label={translate("閉じる")}><X/></button>
    </div>
    <div class="editor-fields">
      {props.failure && <p role="alert">{props.failure}</p>}
      <small>{translate("取り込みのたびに新しいセッションを開始します。過去の実行ログや会話履歴は送りません。")}</small>
      {error() ? <p role="alert">{error()}<button onClick={retry}>{translate("再試行")}</button></p>
        : !page() ? <p role="status">{translate("読み込み中…")}</p> : !page()!.length ? <p>{translate("取り込み履歴はありません。")}</p>
        : page()!.map(run=><IntakeRunRow label={props.label} api={api} agent={agent} id={id} run={run}/>)}
      <div class="actions">
        {before() && <button onClick={()=>setBefore(undefined)}>{translate("最新の取り込み")}</button>}
        {page()?.length===20 && <button onClick={()=>setBefore(page()!.at(-1)!.id)}>{translate("以前の取り込み")}</button>}
      </div>
    </div>
  </dialog>;
}
