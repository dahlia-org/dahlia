import { createSignal, createEffect, Show, untrack } from "solid-js";
import { CheckCircle2, ChevronDown, CircleAlert } from "@lucide/solid";
import type { AutomationAPI } from "../automation-api";
import { intakeToolPageSize, type IntakeHistory, type IntakeRunTarget } from "../../../contract/intake";
import { Confirm } from "../../ConfirmButton";
import { requestError, translate } from "../../language-core";

type Props={api:AutomationAPI;agent:string;id:string;run:IntakeHistory};

function createLogRequest<Value>(load:()=>Promise<Value>) {
  const [value,setValue]=createSignal<Value>();
  const [failure,fail]=createSignal("");
  const [revision,retry]=createSignal(0);
  createEffect(revision,()=>{
    let current=true;
    fail("");
    void load().then(result=>{if (current) setValue(()=>result);},reason=>{if (current) fail(requestError(reason));});
    return ()=>{current=false;};
  });
  const status=()=>failure() ? <small role="alert">{failure()} <button onClick={()=>retry(revision()+1)}>{translate("再試行")}</button></small>
    : !value() ? <small role="status">{translate("読み込み中…")}</small> : null;
  return {value,status};
}

function ToolDetails({api,agent,id,run,ordinal}:{api:AutomationAPI;ordinal:number} & IntakeRunTarget) {
  const load=()=>api.intakeToolDetails({agent,id,run,ordinal});
  const {value,status}=createLogRequest(load);

  const truncated=()=>translate("先頭 64 KiB まで表示しています。続きは保存していません。");
  return <Show when={value()} fallback={status()}><div class="intake-tool-details">
    <strong>{translate("引数")}</strong><pre dir="auto">{value()!.input}</pre>
    {value()!.inputTruncated && <small>{truncated()}</small>}
    <strong>{translate("結果")}</strong>
    {value()!.result===null ? <small>{translate("保存された結果はありません。")}</small> : <pre dir="auto">{value()!.result}</pre>}
    {value()!.resultTruncated && <small>{truncated()}</small>}
  </div></Show>;
}

function ToolPage(props:Props & {after:number;cleared:boolean}) {
  const {api,agent,id,run,after,cleared}=untrack(()=>({...props}));
  const [selected,select]=createSignal<number>();
  const load=()=>api.intakeToolCalls({agent,id,run:run.id,after});
  const {value,status}=createLogRequest(load);

  return <Show when={value()} fallback={status()}><ol start={after+1}>{value()!.map(call=>{
    const Icon=call.failed ? CircleAlert : CheckCircle2;
    const label=translate(call.failed ? "失敗" : "成功");
    const open=()=>!cleared && selected()===call.ordinal;
    const summary=()=><><Icon aria-hidden="true"/><bdi>{call.name}</bdi><small>{label}</small></>;
    return <li data-failed={call.failed}>
      {!cleared && call.hasDetails ? <button class="quiet" aria-expanded={open() ? "true":"false"} onClick={()=>select(open() ? undefined : call.ordinal)}>
        {summary()}<ChevronDown aria-hidden="true"/>
      </button> : <div class="intake-tool-summary">{summary()}</div>}
      {open() && <ToolDetails api={api} agent={agent} id={id} run={run.id} ordinal={call.ordinal}/>}
    </li>;
  })}</ol></Show>;
}

export function IntakeTools(props:Props) {
  const {api,agent,id,run}=props;
  const [after,move]=createSignal(0);
  const [busy,setBusy]=createSignal(false);
  const [cleared,setCleared]=createSignal(false);
  const [error,fail]=createSignal("");
  async function clear() {
    setBusy(true);
    fail("");
    try { await api.clearIntakeToolDetails({agent,id,run:run.id}); setCleared(true); }
    catch (reason) { fail(requestError(reason)); }
    finally { setBusy(false); }
  }
  return <section class="intake-tools">
    <div class="intake-tools-header"><strong>{translate("ツール実行 · {0} 件",run.toolCount)}</strong>
      {!run.detailsCount || cleared() ? <small role="status">{translate("名前と成否のみ")}</small> : run.finished!==null &&
        <Confirm label={translate("詳細を削除")} disabled={busy()} run={()=>void clear()}
          message={translate("今回の引数と結果をすべて削除しますか？ ツール名・成否、依頼・応答、受信箱の提案は残ります。取り消せません。")}/>}
    </div>
    {error() && <small role="alert">{error()}</small>}
    <Show when={after()+":"+cleared()} keyed>{_=> <ToolPage {...props} after={after()} cleared={cleared()}/>}</Show>
    {run.toolCount>intakeToolPageSize && <div class="actions">
      <button disabled={!after()} onClick={()=>move(after()-intakeToolPageSize)}>{translate("前のページ")}</button>
      <small>{after()+1}–{Math.min(after()+intakeToolPageSize,run.toolCount)} / {run.toolCount}</small>
      <button disabled={after()+intakeToolPageSize>=run.toolCount} onClick={()=>move(after()+intakeToolPageSize)}>{translate("次のページ")}</button>
    </div>}
  </section>;
}
