import { createSignal, createEffect, untrack } from "solid-js";
import { Check, ChevronRight, Globe2, KeyRound, LoaderCircle } from "@lucide/solid";
import type { RequestClient } from "../../contract/request";
import { webKeys, webPackage, webProviders, type WebChange, type WebKey, type WebRequests, type WebSettings } from "../../contract/web-access";
import { Confirm } from "../ConfirmButton";
import { createTranslator } from "../language";
import { requestError } from "../language-core";
import "./web-access.css";

type Change = (change:WebChange)=>Promise<boolean>;

function ProviderKeys(props:{state:WebSettings; change:Change; busy:boolean}) {
  const translate=createTranslator();
  const [key,setKey] = createSignal<WebKey>(untrack(()=>props.state.configured[0] ?? webKeys[0]));
  let input!:HTMLInputElement;
  const [filled,setFilled] = createSignal(false);
  const saved = () => props.state.configured.includes(key());
  const provider = () => webProviders[key()];
  async function save(value:string | null) {
    if (!await props.change({action:"key",key:key(),value})) return;
    if (input) input.value = "";
    setFilled(false);
  }
  return <div class="web-keys">
    <small>{translate("キーはこの Mac の専用ファイルに保存します。会話やバックアップには含めません。")}</small>
    <div class="web-key-controls">
      <select aria-label={translate("検索サービス")} disabled={props.busy} value={key()} onChange={event => {
        if (input) input.value="";
        setKey(event.currentTarget.value as WebKey);
        setFilled(false);
      }}>{webKeys.map(item => <option value={item}>{webProviders[item]}{props.state.configured.includes(item) ? " ✓" : ""}</option>)}</select>
      {props.state.installed && <><input type="password" autocomplete="new-password" spellcheck={false} ref={input}
        disabled={props.busy} maxlength={4096} aria-label={translate("{0} の API キー",provider())} placeholder={translate(saved() ? "新しいキーに置き換える" : "API キーを入力")}
        onInput={event => setFilled(!!event.currentTarget.value.trim())} onKeyDown={event => {
          if (event.key !== "Enter" || event.isComposing) return;
          event.preventDefault();
          if (filled()) void save(event.currentTarget.value);
        }}/>
        <button type="button" disabled={props.busy || !filled()} onClick={() => void save(input!.value)}>{translate("保存")}</button></>}
    </div>
    {saved() && <div class="web-key-saved" role="status"><Check aria-hidden="true"/>{translate("{0} のキーを保存済み",provider())}
      <Confirm label={translate("キーを削除")} disabled={props.busy} run={() => void save(null)} message={translate("{0} の API キーを削除しますか？",provider())}/>
    </div>}
  </div>;
}

export function WebAccessSettings({api}:{api:RequestClient<WebRequests>}) {
  const translate=createTranslator();
  const [state,setState] = createSignal<WebSettings>();
  const [pending,setPending] = createSignal<WebChange["action"]>();
  const [expanded,setExpanded] = createSignal(false);
  const [error,setError] = createSignal("");
  const [reload,setReload] = createSignal(0);
  let request:string|undefined;
  function cancel() {
    const id = request;
    if (!id) return;
    request = undefined;
    void api.cancelWebInstall({id}).catch(()=>{});
  }
  createEffect(reload,()=> {
    let active = true;
    api.webSettings({}).then(result => { if (active) setState(result); },reason => { if (active) setError(requestError(reason)); });
    return () => { active = false; cancel(); };
  });

  const change:Change = async change => {
    if (pending() || !state()) return false;
    setPending(change.action);
    setError("");
    if (change.action === "install") request = change.id;
    try {
      const result = await api.changeWebAccess({revision:state()!.revision,change});
      setState(result);
      if (change.action === "remove") setExpanded(false);
      return true;
    } catch (reason) {
      if (change.action !== "install" || request) setError(requestError(reason));
      return false;
    } finally { request = undefined; setPending(undefined); }
  };
  const busy = () => !!pending();
  return <section class="web-settings" aria-label={translate("Web アクセス")}>
    <div class="web-heading"><Globe2 aria-hidden="true"/><div><b>{translate("Web アクセス")}</b>
      <small>{state()?.installed ? translate(state()!.search ? "ページの読み取りと Web 検索" : "ページの読み取りのみ") : `${webPackage.name} · ${webPackage.version}`}</small></div>
      {pending() === "install" ? <button type="button" onClick={cancel}><LoaderCircle aria-hidden="true"/>{translate("中止")}</button>
        : state()?.installed ? <Confirm label={translate("取り除く")} disabled={busy()} run={() => void change({action:"remove"})}
          message={translate("Web ツールを取り除きますか？ 実行を停止し、保存したキーはこの Mac に残します。")}/>
        : <Confirm label={translate("Web ツールを追加")} disabled={!state() || busy()} run={() => void change({action:"install",id:crypto.randomUUID()})}
          message={translate("npm から {0} を取得します。実行には Node.js が必要です。Web 検索はオフで始まります。",`${webPackage.name}@${webPackage.version}`)}/>}
    </div>
    <small role="status">{translate(pending() === "install" ? "Web ツールを追加中…" : "対話中のチャットで公開ページを読み取ります。送信前に毎回内容を確認できます。")}</small>
    {state()?.installed && <div class="web-search"><span>{translate("Web 検索と出典の確認")}</span>
      <button type="button" role="switch" aria-checked={state()!.search ? "true" : "false"} aria-label={translate("Web 検索と出典の確認")} disabled={busy()}
        onClick={() => void change({action:"search",enabled:!state()!.search})}><span/>{translate(state()!.search ? "オン" : "オフ")}</button></div>}
    {state() && (state()!.installed || !!state()!.configured.length) && <>
      <button class="web-key-heading" type="button" aria-expanded={expanded() ? "true" : "false"} disabled={busy()} onClick={() => setExpanded(!expanded())}>
        <KeyRound aria-hidden="true"/>{translate("サービスの API キー")}<small>{translate("保存済み {0} 件",state()!.configured.length)}</small><ChevronRight aria-hidden="true"/>
      </button>
      {expanded() && <ProviderKeys state={state()!} change={change} busy={busy()}/>}
    </>}
    {error() && <div role="alert">{error()}<button type="button" disabled={busy()} onClick={() => {
      setError(""); setState(undefined); setReload(reload()+1);
    }}>{translate("再読込")}</button></div>}
  </section>;
}
