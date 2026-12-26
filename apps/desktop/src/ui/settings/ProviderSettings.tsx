import { translate } from "../language";
import { useEffect, useState } from "react";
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
  const [error,setError] = useState("");
  useEffect(()=>{
    void api.signedIn({}).then(setAccounts).catch(reason=>setError(String(reason)));
  },[api]);

  async function disconnect(provider:Subscription) {
    setError(""); lock(true);
    try {
      await api.signOut({provider});
      await reload();
    } catch (reason) { setError(String(reason)); }
    finally {
      try { setAccounts(await api.signedIn({})); } catch (reason) { setError(String(reason)); }
      lock(false);
    }
  }

  if (!accounts?.length && !error) return null;
  return <fieldset className="details" data-setting="providers.accounts">
    <legend>{translate("以前の Pi 接続")}</legend>
    {settings.analyzeCaptures && <small>{translate("接続や API キーを変更すると、撮影後の自動解析はオフになります。")}</small>}
    {accounts?.map(provider=>{
      return <div className="actions" key={provider}>
        {subscriptions[provider]} {translate("接続済み")}
        <button type="button" disabled={disabled} onClick={()=>disconnect(provider)}>{translate("接続を解除")}</button>
      </div>;
    })}
    {error && <p role="alert">{error}</p>}
  </fieldset>;
}
