import { disconnectModels } from "../contract/model-preferences";
import type { Preferences } from "../contract/preferences";
import { gatewayHost, type GatewayRequests } from "../contract/gateway";
import type { Handlers } from "../contract/request";
import type { PreferenceStore } from "../storage/preferences";

type GatewayAccess = {
  supportsTriage(host:string):Promise<boolean>;
  gatewayLogout(host:string):Promise<void>;
};

export function reviewTriageRequests(preferences:PreferenceStore, gateway:GatewayAccess, changed:(previous:Preferences,next:Preferences)=>void):
  Handlers<Pick<GatewayRequests,"setReviewTriage"|"gatewayLogout">> {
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
  return {
    async setReviewTriage({host,previous}) {
      const selected=host==="" ? "" : gatewayHost(host);
      check(preferences.read().triageHost,previous);
      const request=++generation;
      if (selected===previous) return;
      if (selected && !await gateway.supportsTriage(selected)) {
        throw new Error("この接続先で OpenJev を確認できません。接続を確認して、もう一度選択してください。");
      }
      if (request!==generation) throw new Error("接続が変更されました。もう一度実行してください。");
      save(selected,previous);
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
