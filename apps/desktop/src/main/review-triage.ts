import { disconnectModels } from "../contract/model-preferences";
import type { Preferences } from "../contract/preferences";
import { gatewayHost, type AutoReviewConfig, type AutoReviewRequests, type GatewayRequests } from "../contract/gateway";
import { harnessName, type ProviderRuntime } from "../contract/provider";
import type { Handlers } from "../contract/request";
import type { PreferenceStore } from "../storage/preferences";

type GatewayAccess = {
  models?:ProviderRuntime["models"];
  supportsTriage(host:string):Promise<boolean>;
  gatewayLogout(host:string):Promise<void>;
};

export function reviewTriageRequests(preferences:PreferenceStore, gateway:GatewayAccess, changed:(previous:Preferences,next:Preferences)=>void):
  Handlers<AutoReviewRequests & Pick<GatewayRequests,"setReviewTriage"|"gatewayLogout">> {
  let generation=0;
  function check(current:string,expected:string) {
    if (current!==expected) throw new Error("設定が変更されました。設定を開き直してください。");
  }
  function save(host:string,expected:string) {
    const {previous,next}=preferences.edit(previous=>{
      check(previous.triageHost,expected);
      return {next:{...previous,triageHost:host},agents:[],result:undefined};
    });
    changed(previous,next);
  }
  function read():AutoReviewConfig {
    const {reviewModel,reviewProvider,triageHost}=preferences.read();
    return {reviewModel,reviewProvider,triageHost};
  }
  async function update(previous:AutoReviewConfig,value:AutoReviewConfig) {
    const {reviewModel,reviewProvider}=value;
    const triageHost=value.triageHost==="" ? "" : gatewayHost(value.triageHost);
    function verify(current:AutoReviewConfig) {
      check(current.triageHost,previous.triageHost);
      check(current.reviewModel,previous.reviewModel);
      check(current.reviewProvider,previous.reviewProvider);
    }
    verify(read());
    const request=++generation;
    if (typeof reviewProvider!=="string" || typeof reviewModel!=="string" || !!reviewProvider!==!!reviewModel)
      throw new Error("審査モデルを確認してください。");
    if (reviewModel && (reviewModel!==previous.reviewModel || reviewProvider!==previous.reviewProvider)) {
      const catalog=await gateway.models?.(false,reviewProvider,true,reviewModel);
      if (!catalog?.some(item=>item.model===reviewModel && item.provider===reviewProvider && harnessName(item)==="Pi"))
        throw new Error("審査モデルを確認してください。");
    }
    if (triageHost && triageHost!==previous.triageHost && !await gateway.supportsTriage(triageHost))
      throw new Error("この接続先で OpenJev を確認できません。接続を確認して、もう一度選択してください。");
    if (request!==generation) throw new Error("接続が変更されました。もう一度実行してください。");
    const result=preferences.edit(current=>{
      verify(current);
      return {next:{...current,reviewModel,reviewProvider,triageHost},agents:[],result:undefined};
    });
    changed(result.previous,result.next);
  }
  return {
    autoReviewConfig:read,
    saveAutoReview:({previous,value})=>update(previous,value),
    setReviewTriage({host,previous}) {
      const current=read();
      return update({...current,triageHost:previous},{...current,triageHost:host});
    },
    async gatewayLogout({host}) {
      const selected=gatewayHost(host);
      generation++;
      if (preferences.read().triageHost===selected) save("",selected);
      await gateway.gatewayLogout(selected);
      const {previous,next}=preferences.edit(current=>({
        next:disconnectModels(current,selected),agents:[],result:undefined,
      }));
      if (next!==previous) changed(previous,next);
    },
  };
}
