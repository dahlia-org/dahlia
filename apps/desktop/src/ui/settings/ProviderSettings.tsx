import { translate } from "../language";
import { useEffect, useRef, useState } from "react";
import type { RequestClient } from "../../contract/request";
import { subscriptions, type Subscription, type SubscriptionRequests } from "../../contract/assistant";
import type { AIPreferences } from "../../contract/ai-preferences";

type Props = {
  api: RequestClient<SubscriptionRequests>;
  settings:AIPreferences; disabled:boolean; reload:(refresh?:boolean)=>Promise<void>;
  lock:(locked:boolean)=>void;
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
