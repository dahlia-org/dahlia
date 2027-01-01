import { useEffect, useState } from "react";
import type { Client } from "../contract/api";
import { fallbackLocales } from "../contract/recognition";
import { language, translate } from "./language";

type API = Pick<Client,"speechCatalog">;
type Catalog = Awaited<ReturnType<API["speechCatalog"]>>;

export function useSpeechCatalog(api:API) {
  const [catalog,setCatalog] = useState<Catalog>();
  const [attempt,retry] = useState(0);
  useEffect(()=>{
    let current=true;
    void api.speechCatalog({}).then(result=>{
      if (current) setCatalog(result);
    },()=>{
      if (current) setCatalog({locales:fallbackLocales,detectable:fallbackLocales,verified:false,choices:[]});
    });
    return ()=>{current=false;};
  },[api,attempt]);
  return {catalog,refresh:()=>{setCatalog(undefined);retry(value=>value+1);}};
}

export function SpeechOptions({locales}:{locales:string[]}) {
  const names = new Intl.DisplayNames(language(),{type:"language"});
  return locales.map(locale=><option key={locale} value={locale}>{locale==="auto" ? translate("自動判定") : names.of(locale)}</option>);
}

export function RetrySpeechOptions({api}:{api:API}) {
  const {catalog} = useSpeechCatalog(api);
  return <SpeechOptions locales={catalog?.choices ?? []}/>;
}
