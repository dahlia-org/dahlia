import { useCallback, useEffect, useState } from "react";
import { CheckCircle2, ChevronDown, CircleAlert } from "lucide-react";
import type { Client } from "../../../contract/api";
import { intakeToolPageSize, type IntakeHistory, type IntakeRunTarget } from "../../../contract/intake";
import { ConfirmButton } from "../../ConfirmButton";
import { requestError, translate } from "../../language";

type Props={api:Client;agent:string;id:string;run:IntakeHistory};

function useLogRequest<Value>(load:()=>Promise<Value>) {
  const [value,setValue]=useState<Value>();
  const [failure,fail]=useState("");
  const [revision,retry]=useState(0);
  useEffect(()=>{
    let current=true;
    fail("");
    void load().then(result=>{if (current) setValue(result);},reason=>{if (current) fail(requestError(reason));});
    return ()=>{current=false;};
  },[load,revision]);
  const status=failure ? <small role="alert">{failure} <button onClick={()=>retry(revision+1)}>{translate("再試行")}</button></small>
    : !value ? <small role="status">{translate("読み込み中…")}</small> : null;
  return {value,status};
}

function ToolDetails({api,agent,id,run,ordinal}:{api:Client;ordinal:number} & IntakeRunTarget) {
  const load=useCallback(()=>api.intakeToolDetails({agent,id,run,ordinal}),[api,agent,id,run,ordinal]);
  const {value,status}=useLogRequest(load);
  if (!value) return status;
  const truncated=translate("先頭 64 KiB まで表示しています。続きは保存していません。");
  return <div className="intake-tool-details">
    <strong>{translate("引数")}</strong><pre dir="auto">{value.input}</pre>
    {value.inputTruncated && <small>{truncated}</small>}
    <strong>{translate("結果")}</strong>
    {value.result===null ? <small>{translate("保存された結果はありません。")}</small> : <pre dir="auto">{value.result}</pre>}
    {value.resultTruncated && <small>{truncated}</small>}
  </div>;
}

function ToolPage({api,agent,id,run,after,cleared}:Props & {after:number;cleared:boolean}) {
  const [selected,select]=useState<number>();
  const load=useCallback(()=>api.intakeToolCalls({agent,id,run:run.id,after}),[api,agent,id,run.id,after]);
  const {value,status}=useLogRequest(load);
  if (!value) return status;
  return <ol start={after+1}>{value.map(call=>{
    const Icon=call.failed ? CircleAlert : CheckCircle2;
    const label=translate(call.failed ? "失敗" : "成功");
    const open=!cleared && selected===call.ordinal;
    const summary=<><Icon aria-hidden="true"/><bdi>{call.name}</bdi><small>{label}</small></>;
    return <li key={call.ordinal} data-failed={call.failed}>
      {!cleared && call.hasDetails ? <button className="quiet" aria-expanded={open} onClick={()=>select(open ? undefined : call.ordinal)}>
        {summary}<ChevronDown aria-hidden="true"/>
      </button> : <div className="intake-tool-summary">{summary}</div>}
      {open && <ToolDetails api={api} agent={agent} id={id} run={run.id} ordinal={call.ordinal}/>}
    </li>;
  })}</ol>;
}

export function IntakeTools(props:Props) {
  const {api,agent,id,run}=props;
  const [after,move]=useState(0);
  const [busy,setBusy]=useState(false);
  const [cleared,setCleared]=useState(false);
  const [error,fail]=useState("");
  async function clear() {
    setBusy(true);
    fail("");
    try { await api.clearIntakeToolDetails({agent,id,run:run.id}); setCleared(true); }
    catch (reason) { fail(requestError(reason)); }
    finally { setBusy(false); }
  }
  return <section className="intake-tools">
    <div className="intake-tools-header"><strong>{translate("ツール実行 · {0} 件",run.toolCount)}</strong>
      {!run.detailsCount || cleared ? <small role="status">{translate("名前と成否のみ")}</small> : run.finished!==null &&
        <ConfirmButton label={translate("詳細を削除")} disabled={busy} accept={()=>void clear()}
          message={translate("今回の引数と結果をすべて削除しますか？ ツール名・成否、依頼・応答、受信箱の提案は残ります。取り消せません。")}/>}
    </div>
    {error && <small role="alert">{error}</small>}
    <ToolPage key={after} {...props} after={after} cleared={cleared}/>
    {run.toolCount>intakeToolPageSize && <div className="actions">
      <button disabled={!after} onClick={()=>move(after-intakeToolPageSize)}>{translate("前のページ")}</button>
      <small>{after+1}–{Math.min(after+intakeToolPageSize,run.toolCount)} / {run.toolCount}</small>
      <button disabled={after+intakeToolPageSize>=run.toolCount} onClick={()=>move(after+intakeToolPageSize)}>{translate("次のページ")}</button>
    </div>}
  </section>;
}
