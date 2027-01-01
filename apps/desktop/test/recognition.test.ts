import { expect, test } from "bun:test";
import { captionDetectionLocales, checkedRecognition, defaultRecognition, fallbackLocales, recognitionLocales, speechLanguage, type SpeechCatalog } from "../src/contract/recognition";
import { defaultRecording } from "../src/contract/recording-preferences";
import { requireLanguageChanges, SpeechDirectory } from "../src/main/speech-directory";
import { languageOptions, translationOptions } from "../src/ui/settings/recognition-options";

const locales = ["de-DE","en-GB","en-US","ja-JP","zh-CN","zh-Hant-HK","zh-TW"];
const catalog = {locales,detectable:locales.slice(1)};

test("recognition includes regional variants, separates Chinese scripts and retains only the active exception",()=>{
  expect(recognitionLocales(locales,defaultRecognition)).toEqual(["en-GB","en-US","ja-JP"]);
  expect(recognitionLocales(locales,defaultRecognition,"it-IT")).toEqual(["it-IT","en-GB","en-US","ja-JP"]);
  expect(recognitionLocales(locales,{...defaultRecognition,scope:"all"},"ja-JP")).toEqual(locales);
  expect(recognitionLocales(locales,{...defaultRecognition,selected:["zh-HK"]})).toEqual(["zh-Hant-HK","zh-TW"]);
  expect(recognitionLocales(locales,{...defaultRecognition,selected:["zh-Hans-SG"]})).toEqual(["zh-CN"]);
  expect(["zh-MO","zh-Hans-HK","zh-Hant-CN"].map(speechLanguage)).toEqual(["zh-Hant","zh-Hans","zh-Hant"]);
  expect(checkedRecognition({...defaultRecognition,selected:["zh-CN","zh-TW"]}).selected).toHaveLength(2);
  for (const selected of [[],["en-GB","en-US"],["zh-HK","zh-TW"],["en"],["en_US"],"all"]) {
    expect(()=>checkedRecognition({...defaultRecognition,selected})).toThrow();
  }
});

test("the language editor finds a language across regions and keeps the saved representative",()=>{
  const selected=["en-GB","it-IT"];
  expect(languageOptions(catalog,selected,"en"," ＥｎＧＬＩＳＨ  en-us ")).toMatchObject([
    {code:"en",preferred:"en-GB",enabled:true,detectable:true},
  ]);
  expect(languageOptions(catalog,[],"ja","英語")).toMatchObject([{code:"en",preferred:"en-US",enabled:false}]);
  expect(languageOptions(catalog,selected,"ja","イタリア語")).toMatchObject([{code:"it",enabled:true,detectable:false}]);
  expect(languageOptions({...catalog,verified:false},selected,"ja","イタリア語")[0]?.detectable).toBeUndefined();
  expect(languageOptions(catalog,selected,"en","English Japanese")).toEqual([]);
});

test("translation targets are independent of recognition scope and keep a saved region even when unavailable",()=>{
  expect(translationOptions(["it-CH","it-IT"],"ja-JP","en")[0]?.locale).toBe("it-IT");
  expect(languageOptions({locales:["it-CH","it-IT"],detectable:[]},[],"ja","it")[0]?.preferred).toBe("it-IT");
  expect(translationOptions(locales,"en-GB","en").map(item=>item.locale)).toEqual(["zh-CN","en-GB","de-DE","ja-JP"]);
  expect(translationOptions(locales,"it-IT","en").map(item=>item.locale)).toEqual(["zh-CN","en-US","de-DE","it-IT","ja-JP"]);
  expect(translationOptions([],"fr-CA","ja")).toEqual([{locale:"fr-CA",name:"フランス語"}]);
});

test("speech discovery coalesces requests and retries failures without caching a partial directory",async()=>{
  const pending = Promise.withResolvers<SpeechCatalog>();
  let calls=0;
  const speech=new SpeechDirectory(async()=>{
    calls++;
    if (calls===1) return pending.promise;
    if (calls===2) return {locales:[],detectable:[]};
    if (calls===5) return {locales,detectable:locales};
    if (calls===3) return {locales:["ja-JP"],detectable:["fr-FR"]};
    return {...catalog,locales:[...locales,"en-US"]};
  });
  const first=speech.load(), second=speech.load();
  expect(calls).toBe(1);
  expect(speech.locales).toEqual(fallbackLocales);
  pending.reject(new Error("unavailable"));
  for (const result of [await first,await second,await speech.load(),await speech.load()]) {
    expect(result).toMatchObject({verified:false,locales:fallbackLocales});
  }
  expect(await speech.load()).toEqual({...catalog,verified:true});
  expect(await speech.load()).toEqual({locales,detectable:locales,verified:true});
  expect(calls).toBe(5);
});

test("only new language choices require current support and fixed recognition does not need detection",async()=>{
  const speech=new SpeechDirectory(async()=>catalog);
  await speech.load();
  const previous={...defaultRecording,locale:"it-IT",subtitleLocale:"fr-CA"};
  const recognition={...defaultRecognition,automatic:false,selected:["de-DE"]};
  expect(()=>requireLanguageChanges(previous,{...previous,recognition},speech)).not.toThrow();
  expect(()=>requireLanguageChanges(previous,{...previous,recognition:{...recognition,automatic:true}},speech)).toThrow("自動判定");
  for (const change of [{locale:"fr-FR"},{subtitleLocale:"fr-FR"},{recognition:{...recognition,selected:["fr-FR"]}}]) {
    expect(()=>requireLanguageChanges(previous,{...previous,...change},speech)).toThrow("認識言語");
  }
  expect(()=>requireLanguageChanges(previous,{...previous,locale:"en-GB",subtitleLocale:"",recognition},speech)).not.toThrow();
  expect(()=>requireLanguageChanges(previous,{...previous,translateTo:"zh-TW"},speech)).not.toThrow();
  expect(()=>requireLanguageChanges(previous,{...previous,translateTo:"it-IT"},speech)).toThrow("字幕");
});

test("rechecking installed languages enables a newly installed fixed language for batch detection",async()=>{
  let installed = false;
  const speech = new SpeechDirectory(async()=>({locales,detectable:installed ? ["de-DE"] : []}));
  const previous = {...defaultRecording,subtitleLocale:"de-DE",recognition:{...defaultRecognition,selected:["de-DE"]}};
  const next = {...previous,recognition:{...previous.recognition,automatic:true}};
  await speech.load();
  expect(()=>requireLanguageChanges(previous,next,speech)).toThrow("自動判定");
  installed = true;
  await speech.load();
  expect(()=>requireLanguageChanges(previous,next,speech)).not.toThrow();
});

test("caption readiness shows at most two installed languages, even when batch detection is off",()=>{
  const fixed={...defaultRecognition,automatic:false};
  expect(captionDetectionLocales(locales,fixed,"ja-JP")).toEqual(["ja-JP","en-US"]);
  expect(captionDetectionLocales(["en-GB"],fixed,"ja-JP")).toEqual(["en-GB"]);
  expect(captionDetectionLocales(["de-DE"],fixed,"ja-JP")).toEqual([]);
  expect(captionDetectionLocales(locales,{...fixed,scope:"all"},"zh-TW")).toEqual(["zh-TW","en-US"]);
});

test("failed inventory refresh preserves supported choices without trusting stale installed assets",async()=>{
  let calls=0;
  const speech=new SpeechDirectory(async()=>{
    if (++calls===2) throw Error("unavailable");
    if (calls===3) return {locales,detectable:["invalid"]};
    return catalog;
  });
  await speech.load();
  for (const result of [await speech.load(),await speech.load()]) {
    expect(result).toMatchObject({verified:false,locales});
    expect(speech.detectable).toBeUndefined();
  }
  expect(await speech.load()).toEqual({...catalog,verified:true});
});
