import { createSignal, createEffect } from "solid-js";
import { ArrowUpRight, Box, ChevronRight, Globe, Plus, Radio, ShieldCheck } from "@lucide/solid";
import type { ViewRequests } from "../../contract/agent-views";
import { pluginLimit, type PluginInfo, type PluginSettingsRequests } from "../../contract/chat-plugins";
import type { RequestClient } from "../../contract/request";
import type { WebRequests } from "../../contract/web-access";
import { Confirm } from "../ConfirmButton";
import { createTranslator } from "../language";
import { requestError } from "../language-core";
import { PluginPreview } from "./PluginPreview";
import { WebAccessSettings } from "./WebAccessSettings";
import "./plugins.css";

type Props = {
  api: RequestClient<PluginSettingsRequests & WebRequests & Pick<ViewRequests,"openViewLink">>;
  disabled: boolean;
  open: () => void;
};

function Included({open}:Pick<Props,"open">) {
  const translate=createTranslator();
  return <div class="plugin-list included-plugins">
    <button type="button" aria-haspopup="dialog" onClick={open}>
      <ShieldCheck aria-hidden="true"/><span><b>{translate("AI による操作の審査")}</b><small>pi-auto-review</small></span>
      {translate("審査の設定")}<ArrowUpRight aria-hidden="true"/>
    </button>
    <details class="plugin-events">
      <summary><Radio aria-hidden="true"/><span><b>{translate("チャットでのイベント購読")}</b><small>pi-mcp-events</small></span>
        {translate("使い方")}<ChevronRight aria-hidden="true"/></summary>
      <p>{translate("会議チャットの「＋」で新しい発話の読み取りを許可し、「新しい決定事項を確認して」と質問します。回答中に確定した発話だけが追加され、回答の終了または停止で購読も終わります。")}</p>
      <p>{translate("個人・会議チャットで外部 MCP を選ぶと、そのサービスが提供する資料や更新を今回の回答にだけ利用できます。")}</p>
    </details>
    <details class="plugin-pages">
      <summary><Globe aria-hidden="true"/><span><b>{translate("外部ページの確認")}</b><small>pi-mcp-elicitation</small></span>
        {translate("使い方")}<ChevronRight aria-hidden="true"/></summary>
      <p>{translate("外部 MCP からブラウザでの操作を求められたら、移動先と URL 全文を確認してください。承認方法にかかわらず、ページを開く前とリクエストを再送する前に確認します。")}</p>
    </details>
  </div>;
}

export function PluginSettings(props:Props) {
  const {api,open}=props;
  const translate=createTranslator();
  const [items, setItems] = createSignal<PluginInfo[]>();
  const [adding, setAdding] = createSignal(false);
  const [busy, setBusy] = createSignal(false);
  const [retry, setRetry] = createSignal(0);
  const [error, setError] = createSignal("");
  createEffect(retry,()=> {
    let active = true;
    api.chatPlugins({}).then(list => { if (active) setItems(list); }, reason => { if (active) setError(requestError(reason)); });
    return () => { active = false; };
  });

  async function change(item:PluginInfo, action:"enable"|"disable"|"remove") {
    if (busy()) return;
    setBusy(true);
    setError("");
    try { setItems(await api.changePlugin({id:item.id, action, expected:item.enabled})); }
    catch (reason) { setError(requestError(reason)); }
    finally { setBusy(false); }
  }

  return <fieldset class="details plugin-settings" data-setting="agents.plugins" tabindex={-1} disabled={props.disabled || busy()}>
    <legend>{translate("プラグイン")}</legend>
    <p>{translate("Pi パッケージからスキルとプロンプトを追加できます。チャットで / を入力して選び、下書きを確認してから送信します。")}</p>
    <div class="plugin-heading"><b>{translate("追加したプラグイン")}</b>
      <button type="button" class="primary" disabled={!items() || items()!.length >= pluginLimit} aria-haspopup="dialog" onClick={() => setAdding(true)}>
        <Plus aria-hidden="true"/>{translate("プラグインを追加")}
      </button>
    </div>
    {error() && <div role="alert">{error()}<button type="button" onClick={() => { setItems(undefined); setError(""); setRetry(value => value+1); }}>{translate("再読込")}</button></div>}
    {!items() && !error() && <small role="status">{translate("読み込み中…")}</small>}
    {items() && !items()!.length && <div class="plugin-empty"><Box aria-hidden="true"/><span>{translate("追加するには npm パッケージ名か Git の URL を用意してください。")}</span></div>}
    {!!items()?.length && <><ul class="plugin-list">{items()!.map(item => <li>
      <div class="plugin-meta"><bdi>{item.name}</bdi><small>{item.version} · {translate("スキル {0} 件、プロンプト {1} 件",item.skills,item.prompts)}</small>
        <small dir="ltr">{item.source}</small></div>
      <button type="button" role="switch" aria-checked={item.enabled ? "true" : "false"} aria-label={translate("{0} をチャットで使用",item.name)}
        onClick={() => change(item,item.enabled ? "disable" : "enable")}><span/>{translate(item.enabled ? "オン" : "オフ")}</button>
      <Confirm disabled={busy()} label={translate("取り除く")} message={translate("「{0}」を取り除きますか？ すでに作成した下書きや会話は残ります。",item.name)} run={() => change(item,"remove")}/>
    </li>)}</ul><small>{translate("変更はすぐに反映されます。オフにしても、再度ダウンロードせずに使えます。")}</small></>}
    {items()?.length === pluginLimit && <small>{translate("プラグインは32件までです。")}</small>}
    <WebAccessSettings api={api}/>
    <b>{translate("Dahlia に組み込み済み")}</b><Included open={open}/>
    {adding() && <PluginPreview api={api} close={() => setAdding(false)} added={list => { setItems(list); setError(""); setAdding(false); }}/>}
  </fieldset>;
}
