import { translate } from "../language";
import { useEffect, useRef, useState } from "react";
import type { RequestClient } from "../../contract/request";
import { subscriptions, type Subscription, type SubscriptionRequests } from "../../contract/assistant";
import type { ModelOption } from "../../contract/model-visibility";
import type { AIPreferences } from "../../contract/ai-preferences";
import { defaultChatModel, sameModel } from "../../contract/generation-models";
import { ModelField } from "../ModelField";
import { ReasoningField } from "../ReasoningField";
import { ModelKeys } from "./ModelKeys";

type Props = {
  api: RequestClient<SubscriptionRequests>;
  catalog:ModelOption[]; settings:AIPreferences; disabled:boolean; reload:(refresh?:boolean)=>Promise<void>;
  update:(patch:Partial<AIPreferences>)=>void; lock:(locked:boolean)=>void;
};

export function ProviderSettings({api,settings,disabled,lock,reload}:Props) {
  const [accounts,setAccounts] = useState<Subscription[]>();
  const [pending,setPending] = useState<Subscription>();
  const signingIn = useRef(false);
  const [error,setError] = useState("");
  useEffect(()=>{
    void api.signedIn({}).then(setAccounts).catch(reason=>setError(String(reason)));
    return ()=>{ if (signingIn.current) void api.cancelSignIn({}).catch(()=>{}); };
  },[api]);

  async function connect(provider:Subscription,connected:boolean) {
    setError(""); lock(true);
    try {
      if (connected) await api.signOut({provider});
      else {
        setPending(provider);
        signingIn.current=true;
        await api.signIn({provider});
      }
      await reload();
    } catch (reason) { setError(String(reason)); }
    finally {
      signingIn.current=false;
      setPending(undefined);
      try { setAccounts(await api.signedIn({})); } catch (reason) { setError(String(reason)); }
      lock(false);
    }
  }

  return <>
    <p>{translate("サブスクリプションの接続・解除はすぐに反映されます。認証情報はこのアプリ専用の Pi フォルダに保存します。")}</p>
    {settings.analyzeCaptures && <small>{translate("接続や API キーを変更すると、撮影後の自動解析はオフになります。")}</small>}
    {(Object.keys(subscriptions) as Subscription[]).map(provider=>{
      const connected=accounts?.includes(provider) ?? false;
      return <div className="actions" key={provider}>
        {subscriptions[provider]} {connected && translate("接続済み")}
        <button type="button" disabled={disabled || !accounts} onClick={()=>connect(provider,connected)}>{connected ? translate("接続を解除") : translate("ブラウザでログイン")}</button>
      </div>;
    })}
    {pending && <div role="status">{translate("ブラウザで認証してください。")}<button type="button" onClick={()=>void api.cancelSignIn({}).catch(reason=>setError(String(reason)))}>{translate("ログインを中止")}</button></div>}
    {error && <p role="alert">{error}</p>}
  </>;
}

export function ChatModelSettings({api,catalog,settings,disabled,update,lock,reload,installed}:Props & {installed:boolean}) {
  return <>
    {installed && <ModelKeys api={api} catalog={catalog} disabled={disabled} lock={lock} reload={reload}/>}
    {!catalog.length && <small>{translate("ログインするか API キーを登録すると、接続先のモデルを選べます。")}</small>}
    <div className="generation-models" data-setting="agents.chatEffort">
      <div data-setting="agents.chatModel"><ModelField label={translate("チャットの既定モデル")} empty={translate("未設定")}
        value={settings.model ? defaultChatModel(settings) : undefined} choices={catalog} disabled={disabled}
        onChange={item=>update({provider:item?.provider ?? "",model:item?.model ?? ""})}/></div>
      <ReasoningField levels={catalog.find(item=>sameModel(item,settings))?.levels} value={settings.chatThinking} disabled={disabled}
        change={level=>update({chatThinking:level ?? ""})}
        hint={translate("会話ごとの指定が優先されます。推論強度は要約や自動実行には適用されません。")}/>
    </div>
  </>;
}
