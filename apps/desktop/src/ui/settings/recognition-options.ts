import { fallbackLocales, speechLanguage, type SpeechCatalog } from "../../contract/recognition";

function preferredRegion(code:string, regions:string[]) {
  const usual = new Intl.Locale(code).maximize().region;
  return regions.find(region=>fallbackLocales.includes(region)) ?? regions.find(region=>region.endsWith(`-${usual}`)) ?? regions[0]!;
}

export function translationOptions(locales:string[], current:string, display:string) {
  const names = new Intl.DisplayNames(display,{type:"language"});
  const targets = new Map<string,string[]>();
  for (const locale of [...locales,current]) {
    const code = locale.split("-")[0]!;
    const regions = targets.get(code) ?? [];
    regions.push(locale);
    targets.set(code,regions);
  }
  return [...targets].map(([code,regions])=>({locale:regions.includes(current) ? current : preferredRegion(code,regions),name:names.of(code) ?? code}))
    .sort((left,right)=>left.name.localeCompare(right.name,display));
}

export function languageOptions(catalog:SpeechCatalog & {verified?:boolean}, selected:string[], display:string, query:string) {
  const names = new Intl.DisplayNames(display,{type:"language"});
  const enabled = new Map(selected.map(locale=>[speechLanguage(locale),locale]));
  const detectable = new Set(catalog.detectable.map(speechLanguage));
  const groups = new Map<string,string[]>();
  for (const locale of [...catalog.locales,...selected]) {
    const code=speechLanguage(locale);
    const regions=groups.get(code) ?? [];
    if (!regions.includes(locale)) regions.push(locale);
    groups.set(code,regions);
  }
  const words = query.normalize("NFKC").toLowerCase().trim().split(/\s+/);
  return [...groups].map(([code,regions])=>{
    const name=names.of(code) ?? code;
    const preferred = enabled.get(code) ?? preferredRegion(code,regions);
    const terms=[name,code,...regions,...regions.map(region=>names.of(region))].join(" ").normalize("NFKC").toLowerCase();
    return {code,name,preferred,enabled:enabled.has(code),detectable:catalog.verified===false ? undefined : detectable.has(code),terms};
  }).filter(item=>words.every(word=>item.terms.includes(word))).sort((left,right)=>left.name.localeCompare(right.name,display));
}
