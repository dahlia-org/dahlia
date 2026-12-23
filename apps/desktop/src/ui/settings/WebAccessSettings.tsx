import { useEffect, useRef, useState } from "react";
import { Check, ChevronRight, Globe2, KeyRound, LoaderCircle } from "lucide-react";
import type { RequestClient } from "../../contract/request";
import { webKeys, webPackage, webProviders, type WebChange, type WebKey, type WebRequests, type WebSettings } from "../../contract/web-access";
import { ConfirmButton } from "../ConfirmButton";
import { requestError, translate } from "../language";
import "./web-access.css";

type Change = (change:WebChange)=>Promise<boolean>;

function ProviderKeys({state,change,busy}:{state:WebSettings; change:Change; busy:boolean}) {
  const [key,setKey] = useState<WebKey>(state.configured[0] ?? webKeys[0]);
  const input = useRef<HTMLInputElement>(null);
  const [filled,setFilled] = useState(false);
  const saved = state.configured.includes(key);
  const provider = webProviders[key];
  async function save(value:string | null) {
    if (!await change({action:"key",key,value})) return;
    if (input.current) input.current.value = "";
    setFilled(false);
  }
  return <div className="web-keys">
    <small>{translate("キーはこの Mac の専用ファイルに保存します。会話やバックアップには含めません。")}</small>
    <div className="web-key-controls">
      <select aria-label={translate("検索サービス")} disabled={busy} value={key} onChange={event => {
        setKey(event.target.value as WebKey);
        setFilled(false);
      }}>{webKeys.map(item => <option key={item} value={item}>{webProviders[item]}{state.configured.includes(item) ? " ✓" : ""}</option>)}</select>
      {state.installed && <><input key={key} type="password" autoComplete="new-password" spellCheck={false} ref={input}
        disabled={busy} maxLength={4096} aria-label={translate("{0} の API キー",provider)} placeholder={translate(saved ? "新しいキーに置き換える" : "API キーを入力")}
        onChange={event => setFilled(!!event.target.value.trim())} onKeyDown={event => {
          if (event.key !== "Enter" || event.nativeEvent.isComposing) return;
          event.preventDefault();
          if (filled) void save(event.currentTarget.value);
        }}/>
        <button type="button" disabled={busy || !filled} onClick={() => void save(input.current!.value)}>{translate("保存")}</button></>}
    </div>
    {saved && <div className="web-key-saved" role="status"><Check aria-hidden="true"/>{translate("{0} のキーを保存済み",provider)}
      <ConfirmButton label={translate("キーを削除")} disabled={busy} accept={() => void save(null)} message={translate("{0} の API キーを削除しますか？",provider)}/>
    </div>}
  </div>;
}

export function WebAccessSettings({api}:{api:RequestClient<WebRequests>}) {
  const [state,setState] = useState<WebSettings>();
  const [pending,setPending] = useState<WebChange["action"]>();
  const [expanded,setExpanded] = useState(false);
  const [error,setError] = useState("");
  const [reload,setReload] = useState(0);
  const request = useRef<string | undefined>(undefined);
  function cancel() {
    const id = request.current;
    if (!id) return;
    request.current = undefined;
    void api.cancelWebInstall({id}).catch(()=>{});
  }
  useEffect(() => {
    let active = true;
    api.webSettings({}).then(result => { if (active) setState(result); },reason => { if (active) setError(requestError(reason)); });
    return () => { active = false; cancel(); };
  },[api,reload]);

  const change:Change = async change => {
    if (pending || !state) return false;
    setPending(change.action);
    setError("");
    if (change.action === "install") request.current = change.id;
    try {
      const result = await api.changeWebAccess({revision:state.revision,change});
      setState(result);
      if (change.action === "remove") setExpanded(false);
      return true;
    } catch (reason) {
      if (change.action !== "install" || request.current) setError(requestError(reason));
      return false;
    } finally { request.current = undefined; setPending(undefined); }
  };
  const busy = !!pending;
  return <section className="web-settings" aria-label={translate("Web アクセス")}>
    <div className="web-heading"><Globe2 aria-hidden="true"/><div><b>{translate("Web アクセス")}</b>
      <small>{state?.installed ? translate(state.search ? "ページの読み取りと Web 検索" : "ページの読み取りのみ") : `${webPackage.name} · ${webPackage.version}`}</small></div>
      {pending === "install" ? <button type="button" onClick={cancel}><LoaderCircle aria-hidden="true"/>{translate("中止")}</button>
        : state?.installed ? <ConfirmButton label={translate("取り除く")} disabled={busy} accept={() => void change({action:"remove"})}
          message={translate("Web ツールを取り除きますか？ 実行を停止し、保存したキーはこの Mac に残します。")}/>
        : <ConfirmButton label={translate("Web ツールを追加")} disabled={!state || busy} accept={() => void change({action:"install",id:crypto.randomUUID()})}
          message={translate("npm から {0} を取得します。実行には Node.js が必要です。Web 検索はオフで始まります。",`${webPackage.name}@${webPackage.version}`)}/>}
    </div>
    <small role="status">{translate(pending === "install" ? "Web ツールを追加中…" : "対話中のチャットで公開ページを読み取ります。送信前に毎回内容を確認できます。")}</small>
    {state?.installed && <div className="web-search"><span>{translate("Web 検索と出典の確認")}</span>
      <button type="button" role="switch" aria-checked={state.search} aria-label={translate("Web 検索と出典の確認")} disabled={busy}
        onClick={() => void change({action:"search",enabled:!state.search})}><span/>{translate(state.search ? "オン" : "オフ")}</button></div>}
    {state && (state.installed || !!state.configured.length) && <>
      <button className="web-key-heading" type="button" aria-expanded={expanded} disabled={busy} onClick={() => setExpanded(!expanded)}>
        <KeyRound aria-hidden="true"/>{translate("サービスの API キー")}<small>{translate("保存済み {0} 件",state.configured.length)}</small><ChevronRight aria-hidden="true"/>
      </button>
      {expanded && <ProviderKeys state={state} change={change} busy={busy}/>}
    </>}
    {error && <div role="alert">{error}<button type="button" disabled={busy} onClick={() => {
      setError(""); setState(undefined); setReload(reload+1);
    }}>{translate("再読込")}</button></div>}
  </section>;
}
