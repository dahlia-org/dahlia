import { useCallback, useState } from "react";
import { Link2 } from "lucide-react";
import type { Client } from "../../../contract/api";
import { intakeKind, type IntakeConnection } from "../../../contract/gateway";
import { sameRegistration, type IntakeConnector } from "../../../contract/intake";
import { ConfirmButton } from "../../ConfirmButton";
import { language, requestError, translate } from "../../language";
import { EditorDialog } from "../../EditorDialog";
import { useTaskPage } from "../agent-data";
import { IntakeSetup, useIntakeCatalog } from "./IntakeCatalog";
import { connectionLabel } from "./labels";
import { frequency } from "./labels";

type Props={api:Client;changes:EventTarget;agent:string};
const purpose=({purpose}:IntakeConnector)=>purpose[language()] ?? purpose.en;

function AssignmentEditor({api,changes,agent,item,close}:Props & {item:IntakeConnector;close:()=>void}) {
  const {catalog,failure,retry}=useIntakeCatalog(api,agent,"connections");
  const [selection,select]=useState<IntakeConnection>();
  const connections=catalog?.connections.filter(candidate=>intakeKind(candidate.service)===item.kind &&
    (!item.connection || !sameRegistration(item.connection,candidate))) ?? [];
  const missing=failure || (catalog && !connections.length && (catalog.partial ? translate("接続を確認できません。") : translate("割り当てられる接続がありません。「コネクタ」で同じ種類のサービスを追加してください。")));
  async function save() {
    if (!selection) return;
    await api.assignIntake({agent,connector:item.id,expected:item.expected,assignment:{connection:selection}});
    close();
  }
  return <EditorDialog title={translate(item.connection ? "割り当てを変更" : "接続を割り当て")} close={close} save={save}
    dirty={!!selection} disabled={!selection} submit={translate("停止状態で割り当てる")}>
    <div className="intake-assignment"><strong><bdi>{item.name}</bdi></strong><small>{purpose(item)}</small>
      <ul>{item.sources.map(({name,minutes},index)=><li key={index}><bdi>{name}</bdi><span>{frequency(minutes)}</span></li>)}</ul>
    </div>
    {missing ? <IntakeSetup changes={changes} message={missing} retry={retry}/> : !catalog ?
      <small role="status">{translate("読み込み中…")}</small> : <>
        <label>{translate("読み取るサービス")}<select required value={selection ? connections.indexOf(selection) : ""}
          onChange={event=>select(connections[Number(event.target.value)])}>
          <option value="" disabled>{translate("登録済みの接続を選択")}</option>
          {connections.map((connection,index)=><option key={index} value={index}>{connectionLabel(connection)}</option>)}
        </select></label>
        <div className="intake-sharing">
          {item.configured && <p>{translate("以前の取り込みを停止し、条件を引き継ぎます。履歴は以前の接続に残り、新しい接続では過去24時間から始めます。")}</p>}
          <p>{translate("割り当てだけでは読み取りません。取り込み元ごとに条件と共有範囲を確認して再開してください。")}</p>
        </div>
      </>}
  </EditorDialog>;
}

export function IntakeConnectors({api,changes,agent,restricted}:Props & {restricted:boolean}) {
  const load=useCallback(()=>api.intakeConnectors({agent}),[api,agent]);
  const {page,error,retry}=useTaskPage(load,changes,agent);
  const [editing,edit]=useState<IntakeConnector>();
  const [busy,setBusy]=useState(false);
  const [failure,fail]=useState("");
  async function detach({id,expected}:IntakeConnector) {
    setBusy(true);
    fail("");
    try { await api.assignIntake({agent,connector:id,expected,assignment:null}); }
    catch (reason) { fail(requestError(reason)); }
    finally { setBusy(false); }
  }
  return <>
    {(error || failure) && <p role="alert">{requestError(error || failure)}<button onClick={()=>{fail("");retry();}}>{translate("再試行")}</button></p>}
    {page?.map(item=><div className="intake-connector" key={item.id}>
      <div className="intake-connector-info">
        <div><span className="intake-role"><Link2 aria-hidden="true"/>{translate(item.required ? "必須" : "任意")}</span><bdi>{item.name}</bdi></div>
        <small>{purpose(item)}</small>
        <small>{item.connection ? <bdi>{connectionLabel(item.connection)}</bdi> : translate("接続未割り当て")} · {translate("取り込み元 {0} 件",item.sources.length)}</small>
      </div>
      <div className="actions">
        {item.kind ? <button disabled={busy || restricted} onClick={()=>{fail("");edit(item);}}>{translate(item.connection ? "割り当てを変更" : "接続を割り当て")}</button>
          : <small>{translate("取り込み元のサービスの種類を確認してください。")}</small>}
        {item.connection && <ConfirmButton label={translate("割り当てを解除")}
          disabled={busy} accept={()=>void detach(item)} message={translate("「{0}」の取り込み元をすべて停止しますか？ 条件と履歴は残り、ほかの Bot の接続には影響しません。",item.name)}/>}
      </div>
    </div>)}
    {editing && <AssignmentEditor api={api} changes={changes} agent={agent} item={editing} close={()=>edit(undefined)}/>}
  </>;
}
