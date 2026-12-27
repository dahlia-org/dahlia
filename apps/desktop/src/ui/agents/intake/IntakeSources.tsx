import { useState } from "react";
import { ChevronRight, History, Inbox, Mail, MessagesSquare, Pause, Play, Plus, Square } from "lucide-react";
import type { Client } from "../../../contract/api";
import { canRecordIntake } from "../../../contract/agent-tools";
import type { Agent } from "../../../contract/assistant";
import type { ModelChoice } from "../../../contract/provider";
import { intakeKind } from "../../../contract/gateway";
import { canResume, intakeRestricted, type IntakeRequests, type IntakeSource } from "../../../contract/intake";
import { ConfirmButton } from "../../ConfirmButton";
import { requestError, translate } from "../../language";
import { useDestinationLabel } from "../../model-catalog";
import { IntakeEditor } from "./IntakeEditor";
import { IntakeConnectors } from "./IntakeConnectors";
import { IntakeLog } from "./IntakeLog";
import { bindingReason, frequency, resultLabel, runTime } from "./labels";
import { routeLabel, type BotThreads } from "../automation-route";
import "./intake.css";

type Props={api:Client; changes:EventTarget; agent:Agent; sources:IntakeSource[]; model?:ModelChoice|null; threads?:BotThreads; settings:()=>void};
type Action=IntakeRequests["changeIntake"]["params"]["action"];
type RowProps={source:IntakeSource; busy:boolean; paused:boolean; restricted:boolean; threads?:BotThreads;
  change:(action:Action)=>void; edit:()=>void; history:()=>void};

function IntakeRow({source,busy,paused,restricted,threads,change,edit,history}:RowProps) {
  const modelLabel=useDestinationLabel();
  const {rule,connection,enabled,last}=source;
  const Icon={mail:Mail,slack:MessagesSquare,other:Inbox}[intakeKind(connection.service) ?? "other"];
  const running=last?.status==="running";
  const resumable=!restricted && canResume(source) && last?.status!=="disconnected";
  const status=last?.status==="disconnected" ? translate("接続解除済み") : !enabled || !resumable || paused ? translate("停止中")
    : running ? translate("取り込み中…") : translate("次回 {0}",runTime(source.due));
  return <article className="agent-task intake-source">
    <div className="agent-task-meta"><Icon aria-hidden="true"/><bdi><b>{rule.name}</b></bdi><span>{frequency(rule.minutes)}</span><span>{status}</span>
      <div className="actions"><button className="quiet" aria-label={translate("取り込みのスレッド")} onClick={history}><History/></button>
        {enabled ? <button onClick={()=>change("pause")} disabled={busy}><Pause/>{translate("一時停止")}</button>
          : resumable && <button onClick={edit} disabled={busy}><Play/>{translate("再開")}</button>}
      </div>
    </div>
    <small><bdi>{connection.service} · {connection.host}</bdi> → <bdi>{modelLabel(source.destination)}</bdi></small>
    {rule.route && <small>{routeLabel(rule.route,threads)}</small>}
    {source.keepToolDetails && <small className="intake-retaining">{translate("ツールの詳細を保存中")}</small>}
    {!canResume(source) && <small>{bindingReason(source)}</small>}
    {last && !running && last.status!=="disconnected" && <small data-result={last.status}>{runTime(last.started)} · {resultLabel(last)}</small>}
    <div className="actions"><button disabled={busy} onClick={edit}>{translate("編集")}</button>
      {running ? <button disabled={busy} onClick={()=>change("stop")}><Square/>{translate("今回のみ停止")}</button>
        : enabled && resumable && <button disabled={busy || paused} onClick={()=>change("run")}>{translate("今すぐ実行")}</button>}
      <ConfirmButton label={translate("取り込み元を削除")} disabled={busy} accept={()=>change("delete")}
        message={source.binding && source.binding.state!=="retired" ? translate("「{0}」をパッケージの定義から外し、取り込み元と履歴、元のリンクを削除しますか？ 受信箱の提案は残ります。",rule.name)
          : translate("「{0}」の取り込みを停止し、履歴と元のリンクを削除しますか？ 受信箱の提案は残ります。",rule.name)}/>
    </div>
  </article>;
}

export function IntakeSources({api,changes,agent,sources,model,threads,settings}:Props) {
  const modelLabel=useDestinationLabel();
  const [editing,edit]=useState<IntakeSource|"new">();
  const [selected,select]=useState<string>();
  const [busy,setBusy]=useState(false);
  const [error,fail]=useState("");
  const history=sources.find(source=>source.id===selected);
  async function change({id,revision}:IntakeSource,action:Action) {
    setBusy(true);
    fail("");
    try { await api.changeIntake({agent:agent.id,id,revision,action}); }
    catch (reason) { fail(requestError(reason)); }
    finally { setBusy(false); }
  }
  const retired=sources.filter(source=>source.binding?.state==="retired");
  const restricted=!canRecordIntake(agent.bundle?.tools,agent.workerDenied);
  function row(source:IntakeSource) {
    return <IntakeRow key={source.id} source={source} busy={busy} paused={agent.paused} restricted={restricted} threads={threads}
      change={action=>void change(source,action)} edit={()=>edit(source)} history={()=>{fail("");select(source.id);}}/>;
  }
  return <section className="intake-sources" aria-label={translate("取り込み元")}>
    <div className="intake-heading">
      <div className="intake-title"><h3>{translate("取り込み元")}</h3>
        <button className="quiet intake-default" aria-description={translate("取り込みの既定モデル")} onClick={settings}>
          <bdi>{model ? modelLabel(model) : translate("取り込みの既定モデル")}</bdi><ChevronRight aria-hidden="true"/>
        </button>
        {restricted ? <small role="status">{translate(intakeRestricted)}</small> : !sources.length && <small>{translate("条件に合うメールや Slack 投稿をイベント受信箱に記録します。")}</small>}
      </div>
      <button className="quiet" disabled={restricted} onClick={()=>edit("new")}><Plus/>{translate("取り込み元を追加")}</button>
    </div>
    {agent.bundle && <IntakeConnectors api={api} changes={changes} agent={agent.id} restricted={restricted} defaultModel={model}/>}
    {error && !history && <p role="alert">{error}</p>}
    {sources.filter(source=>source.binding?.state!=="retired").map(row)}
    {!!retired.length && <details className="intake-retired"><summary>{translate("接続変更前の取り込み元 · {0}",retired.length)}</summary>{retired.map(row)}</details>}
    {editing && <IntakeEditor api={api} changes={changes} agent={agent.id} restricted={restricted} defaultModel={model} threads={threads}
      initial={editing==="new" ? undefined : editing} close={()=>edit(undefined)}/>}
    {history && <IntakeLog api={api} changes={changes} source={history} name={agent.name} close={()=>select(undefined)}
      stop={()=>void change(history,"stop")} busy={busy} failure={error}/>}
  </section>;
}
