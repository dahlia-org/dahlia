import { useEffect, useState } from "react";
import { ArrowUpRight, Box, ChevronRight, Globe, Plus, Radio, ShieldCheck, WandSparkles } from "lucide-react";
import type { ViewRequests } from "../../contract/agent-views";
import { pluginLimit, type PluginInfo, type PluginSettingsRequests } from "../../contract/chat-plugins";
import type { RequestClient } from "../../contract/request";
import type { WebRequests } from "../../contract/web-access";
import { ConfirmButton } from "../ConfirmButton";
import { requestError, translate } from "../language";
import { PluginPreview } from "./PluginPreview";
import { WebAccessSettings } from "./WebAccessSettings";
import "./plugins.css";

type Props = {
  api: RequestClient<PluginSettingsRequests & WebRequests & Pick<ViewRequests,"openViewLink">>;
  disabled: boolean;
  open: (target:{page:"runtime"|"skills"; focus?:string}) => void;
};

function Included({open}:Pick<Props,"open">) {
  return <div className="plugin-list included-plugins">
    <button type="button" onClick={() => open({page:"runtime",focus:"agents.autoReviewModel"})}>
      <ShieldCheck aria-hidden="true"/><span><b>{translate("AI による操作の審査")}</b><small>pi-auto-review</small></span>
      {translate("審査の設定")}<ArrowUpRight aria-hidden="true"/>
    </button>
    <button type="button" onClick={() => open({page:"skills"})}>
      <WandSparkles aria-hidden="true"/><span><b>{translate("スキルの安全チェック")}</b><small>pi-hermes-skills</small></span>
      {translate("マイスキル")}<ArrowUpRight aria-hidden="true"/>
    </button>
    <details className="plugin-events">
      <summary><Radio aria-hidden="true"/><span><b>{translate("チャットでのイベント購読")}</b><small>pi-mcp-events</small></span>
        {translate("使い方")}<ChevronRight aria-hidden="true"/></summary>
      <p>{translate("会議チャットの「＋」で新しい発話の読み取りを許可し、「新しい決定事項を確認して」と質問します。回答中に確定した発話だけが追加され、回答の終了または停止で購読も終わります。")}</p>
      <p>{translate("個人・会議チャットで外部 MCP を選ぶと、そのサービスが提供する資料や更新を今回の回答にだけ利用できます。")}</p>
    </details>
    <details className="plugin-pages">
      <summary><Globe aria-hidden="true"/><span><b>{translate("外部ページの確認")}</b><small>pi-mcp-elicitation</small></span>
        {translate("使い方")}<ChevronRight aria-hidden="true"/></summary>
      <p>{translate("外部 MCP からブラウザでの操作を求められたら、移動先と URL 全文を確認してください。承認方法にかかわらず、ページを開く前とリクエストを再送する前に確認します。")}</p>
    </details>
  </div>;
}

export function PluginSettings({api, disabled, open}:Props) {
  const [items, setItems] = useState<PluginInfo[]>();
  const [adding, setAdding] = useState(false);
  const [busy, setBusy] = useState(false);
  const [retry, setRetry] = useState(0);
  const [error, setError] = useState("");
  useEffect(() => {
    let active = true;
    api.chatPlugins({}).then(list => { if (active) setItems(list); }, reason => { if (active) setError(requestError(reason)); });
    return () => { active = false; };
  }, [api,retry]);

  async function change(item:PluginInfo, action:"enable"|"disable"|"remove") {
    if (busy) return;
    setBusy(true);
    setError("");
    try { setItems(await api.changePlugin({id:item.id, action, expected:item.enabled})); }
    catch (reason) { setError(requestError(reason)); }
    finally { setBusy(false); }
  }

  return <fieldset className="details plugin-settings" data-setting="agents.plugins" tabIndex={-1} disabled={disabled || busy}>
    <legend>{translate("プラグイン")}</legend>
    <p>{translate("Pi パッケージからスキルとプロンプトを追加できます。チャットで / を入力して選び、下書きを確認してから送信します。")}</p>
    <div className="plugin-heading"><b>{translate("追加したプラグイン")}</b>
      <button type="button" className="primary" disabled={!items || items.length >= pluginLimit} aria-haspopup="dialog" onClick={() => setAdding(true)}>
        <Plus aria-hidden="true"/>{translate("プラグインを追加")}
      </button>
    </div>
    {error && <div role="alert">{error}<button type="button" onClick={() => { setItems(undefined); setError(""); setRetry(value => value+1); }}>{translate("再読込")}</button></div>}
    {!items && !error && <small role="status">{translate("読み込み中…")}</small>}
    {items && !items.length && <div className="plugin-empty"><Box aria-hidden="true"/><span>{translate("追加するには npm パッケージ名か Git の URL を用意してください。")}</span></div>}
    {!!items?.length && <><ul className="plugin-list">{items.map(item => <li key={item.id}>
      <div className="plugin-meta"><bdi>{item.name}</bdi><small>{item.version} · {translate("スキル {0} 件、プロンプト {1} 件",item.skills,item.prompts)}</small>
        <small dir="ltr">{item.source}</small></div>
      <button type="button" role="switch" aria-checked={item.enabled} aria-label={translate("{0} をチャットで使用",item.name)}
        onClick={() => change(item,item.enabled ? "disable" : "enable")}><span/>{translate(item.enabled ? "オン" : "オフ")}</button>
      <ConfirmButton label={translate("取り除く")} message={translate("「{0}」を取り除きますか？ すでに作成した下書きや会話は残ります。",item.name)} accept={() => change(item,"remove")}/>
    </li>)}</ul><small>{translate("変更はすぐに反映されます。オフにしても、再度ダウンロードせずに使えます。")}</small></>}
    {items?.length === pluginLimit && <small>{translate("プラグインは32件までです。")}</small>}
    <WebAccessSettings api={api}/>
    <b>{translate("Dahlia に組み込み済み")}</b><Included open={open}/>
    {adding && <PluginPreview api={api} close={() => setAdding(false)} added={list => { setItems(list); setError(""); setAdding(false); }}/>}
  </fieldset>;
}
