import { useState } from "react";
import { Cable, RefreshCw, Settings2 } from "lucide-react";
import type { ServiceSelection } from "../contract/gateway";
import { requestError, translate } from "./language";
import type { ExternalService } from "./useExternalService";
import "./external-tools.css";

const key = ({host, service}: ServiceSelection) => `${host}/${service}`;

export function ServicePicker({picker, disabled, interactive}: {picker:ExternalService; disabled:boolean; interactive?:boolean}) {
  const {catalog, required, choose, refresh, manage} = picker;
  const [error, setError] = useState("");
  async function configure() {
    setError("");
    try {
      if (!await manage?.()) setError(translate("ダイアログを閉じてから再度お試しください。"));
    } catch (reason) { setError(requestError(reason)); }
  }

  if (!catalog) return <button className="service-start" type="button" disabled={disabled} onClick={refresh}>
    <Cable/>{translate("外部 MCP を選択…")}
  </button>;
  const {options, choice, loading} = catalog;
  const label = translate(required ? "今回だけ使う外部 MCP（実行ごとに確認）" : "今回だけ使う外部 MCP");
  return <div className="service-picker" aria-busy={loading}>
    <div className="service-heading">
      <span>{label}</span>
      {manage && <button type="button" className="quiet service-manage" disabled={disabled} onClick={configure}>
        <Settings2/>{translate("接続を管理")}
      </button>}
      <button className="quiet" type="button" disabled={disabled || loading} onClick={refresh}
        aria-label={translate("一覧を更新")}><RefreshCw/></button>
    </div>
    {!!options.length && <select aria-label={label} disabled={disabled || loading}
      value={choice === "removed" ? "removed" : choice ? key(choice) : "-1"}
      onChange={event => choose(options.find(item => key(item) === event.target.value))}>
      {choice === "removed" && <option value="removed" disabled>{translate("選択してください")}</option>}
      <option value="-1">{translate("使わない")}</option>
      {options.map(item => <option key={key(item)} value={key(item)}>{item.service} · {item.host}</option>)}
    </select>}
    {loading ? <small role="status">{translate("接続を確認中…")}</small>
      : catalog.error ? <div className="service-problem" role="alert"><span>{catalog.error}</span>
        <button type="button" disabled={disabled} onClick={refresh}>{translate("再試行")}</button></div>
      : !options.length && <small>{translate("設定で Databricks に接続し、{0} を有効にしてください。", required ?? translate("MCP サービス"))}</small>}
    {choice === "removed" && <small role="alert">{translate("選択した接続が無効になりました。別の接続を選ぶか、選択を解除してください。")}</small>}
    {interactive && choice && choice !== "removed" && !loading && !catalog.error && <small role="status">
      {translate("対応するサービスでは資料の参照や更新の購読もできます。回答が終わると購読は停止します。")}
    </small>}
    {picker.blocked && !loading && <button type="button" disabled={disabled} onClick={()=>choose()}>{translate("選択を解除")}</button>}
    {error && <small role="alert">{error}</small>}
  </div>;
}
