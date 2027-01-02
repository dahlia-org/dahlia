export const fallbackLocales = ["ja-JP", "en-US", "zh-CN", "ko-KR", "fr-FR", "de-DE", "es-ES"];
export type SpeechCatalog = {locales:string[]; detectable:string[]};
export type Recognition = {automatic:boolean; scope:"all"|"selected"; selected:string[]};
export type LanguageDetection = "off" | "all" | string[];

export const defaultRecognition: Recognition = {automatic:false, scope:"selected", selected:["ja-JP","en-US"]};

export function speechLocale(value:unknown):value is string {
  return typeof value==="string" && /^[a-z]{2,3}(?:-[A-Z][a-z]{3})?-(?:[A-Z]{2}|[0-9]{3})$/.test(value);
}

export function speechLanguage(locale:string) {
  const [language,script] = locale.split("-");
  if (language!=="zh") return language!;
  if (script==="Hans" || script==="Hant") return `zh-${script}`;
  return ["TW","HK","MO"].includes(script!) ? "zh-Hant" : "zh-Hans";
}

export function validateDetection(value:unknown):LanguageDetection {
  if (value==="off" || value==="all") return value;
  if (!Array.isArray(value) || !value.length || value.length>256 || new Set(value).size!==value.length || !value.every(speechLocale)) {
    throw new Error("自動判定の候補を選択してください。");
  }
  return [...value];
}

export function checkedRecognition(value:unknown):Recognition {
  if (!value || typeof value!=="object") throw new Error("認識言語を選択してください。");
  const {scope,automatic,selected} = value as Recognition;
  const locales = validateDetection(selected);
  if ((scope!=="all" && scope!=="selected") || typeof automatic!=="boolean" || !Array.isArray(locales) ||
      new Set(locales.map(speechLanguage)).size!==locales.length) throw new Error("認識言語を選択してください。");
  return {automatic,scope,selected:locales};
}

export function previousRecognition(value:unknown):Recognition {
  const detection = validateDetection(value);
  return {automatic:detection!=="off", scope:Array.isArray(detection) ? "selected" : "all",
    selected:Array.isArray(detection) ? detection : [...defaultRecognition.selected]};
}

export function detectionCandidates({scope,selected}:Recognition) {
  return scope==="all" ? "all" as const : [...selected];
}

export function captionLocales(locales:string[], {recognition,subtitleLocale,locale}:{recognition:Recognition;subtitleLocale:string;locale:string}) {
  const current=subtitleLocale==="auto" ? undefined : subtitleLocale || locale;
  return ["auto",...recognitionLocales(locales,recognition,current)];
}

export function recognitionLocales(locales:string[], {scope,selected}:Recognition, current?:string) {
  const enabled = new Set(selected.map(speechLanguage));
  const choices = locales.filter(locale=>scope==="all" || enabled.has(speechLanguage(locale)));
  if (current && !choices.includes(current)) choices.unshift(current);
  return choices;
}

// Match the native SpeechLocaleCatalog order when showing the two active caption languages.
export function captionDetectionLocales(installed:string[], recognition:Recognition, preferred:string) {
  const available=recognitionLocales(installed,recognition);
  const order=[preferred,...(recognition.scope==="selected" ? recognition.selected : []),"en-US",...available];
  const codes=new Set(order.map(speechLanguage));
  const result:string[]=[];
  for (const code of codes) {
    const locale=order.find(id=>available.includes(id) && speechLanguage(id)===code);
    if (locale) result.push(locale);
    if (result.length===2) break;
  }
  return result;
}
