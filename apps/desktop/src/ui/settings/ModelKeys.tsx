import { useRef, useState } from "react";
import { Check, ChevronRight, KeyRound } from "lucide-react";
import type { ModelKeyProvider, SubscriptionRequests } from "../../contract/assistant";
import type { RequestClient } from "../../contract/request";
import { ConfirmButton } from "../ConfirmButton";
import { requestError, translate } from "../language";
import "./model-keys.css";

type Props = {
  api:RequestClient<Pick<SubscriptionRequests,"changeModelKey">>;
  providers:ModelKeyProvider[]; provider?:string; disabled:boolean; modal?:boolean;
  saveKey:(task:()=>Promise<void>)=>Promise<void>; changed:(provider:string,saved:boolean)=>void;
};

export function ModelKeys({api,providers,provider,disabled,modal,saveKey,changed}:Props) {
  const [open,expand]=useState(false);
  const [selected,select]=useState("");
  const [error,fail]=useState("");
  const [filled,fill]=useState(false);
  const input=useRef<HTMLInputElement>(null);
  const choices=providers.filter(item=>item.saved===!!provider);
  const current=choices.find(item=>item.provider===(provider ?? selected));
  function save(key:string|null) {
    if (!current || disabled) return;
    fail("");
    return saveKey(async()=>{
      try {
        await api.changeModelKey({provider:current.provider,key});
        if (input.current) input.current.value="";
        fill(false);
        expand(false);
        changed(current.provider,key!==null);
      } catch (reason) {
        if (!modal) throw reason;
        fail(requestError(reason));
      }
    });
  }

  return <div className="model-keys">
    <button type="button" className="quiet" aria-expanded={open} disabled={disabled} onClick={()=>{
      expand(!open);fill(false);
    }}>
      <KeyRound aria-hidden="true"/>{translate("モデルの API キー")}
      <small>{provider ? translate("キーを保存済み") : translate("接続先を追加")}</small><ChevronRight aria-hidden="true"/>
    </button>
    {open && <div className="model-key-editor">
      <small>{translate("キーは macOS キーチェーンに保存し、すぐに反映します。既定モデルは変わりません。")}</small>
      {!provider && <select aria-label={translate("API キーの接続先")} value={current?.provider ?? ""} disabled={disabled}
        onChange={event=>{select(event.target.value);fill(false);fail("");}}>
        <option value="">{translate("接続先を選択…")}</option>
        {choices.sort((a,b)=>a.provider.localeCompare(b.provider)).map(({provider})=><option key={provider} value={provider}>{provider}</option>)}
      </select>}
      {current && <>
        {current.provider==="anthropic" && <small>{translate("API キーを保存している場合は Claude サブスクリプションよりも優先します。")}</small>}
        <div className="model-key-input">
          <input key={current.provider} type="password" autoComplete="new-password" spellCheck={false} maxLength={8192} ref={input}
            aria-label={translate("{0} の API キー",current.provider)} disabled={disabled}
            placeholder={translate(current.saved ? "新しいキーに置き換える" : "API キーを入力")}
            onChange={event=>fill(!!event.target.value.trim())} onKeyDown={event=>{
              if (event.key!=="Enter" || event.nativeEvent.isComposing) return;
              event.preventDefault();
              if (filled) void save(event.currentTarget.value);
            }}/>
          <button type="button" disabled={!filled || disabled} onClick={()=>void save(input.current!.value)}>{translate("キーを保存")}</button>
        </div>
        {current.saved && <div className="model-key-saved" role="status"><Check aria-hidden="true"/>{translate("{0} のキーを保存済み",current.provider)}
          <ConfirmButton label={translate("キーを削除")} message={translate("{0} の API キーを削除しますか？",current.provider)}
            disabled={disabled} accept={()=>void save(null)}/>
        </div>}
      </>}
    </div>}
    {error && <p role="alert">{error}</p>}
  </div>;
}
