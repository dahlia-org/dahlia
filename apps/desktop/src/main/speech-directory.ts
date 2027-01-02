import { fallbackLocales, recognitionLocales, speechLocale, type SpeechCatalog } from "../contract/recognition";
import type { RecordingPreferences } from "../contract/recording-preferences";

export class SpeechDirectory {
  private supported?:string[];
  private installed?:string[];
  private pending?:Promise<void>;

  constructor(private inspect:()=>Promise<SpeechCatalog>) {}

  get locales() { return this.supported ?? fallbackLocales; }
  get detectable() { return this.installed; }

  async load() {
    this.pending ??= this.inspect().then(({locales,detectable})=>{
      if (!Array.isArray(locales) || !locales.length || !locales.every(speechLocale) || !Array.isArray(detectable) ||
          !detectable.every(locale=>locales.includes(locale))) { this.installed=undefined; return; }
      this.supported = [...new Set(locales)];
      this.installed = [...new Set(detectable)];
    }).catch(()=>{this.installed=undefined;}).finally(()=>{this.pending=undefined;});
    await this.pending;
    return {locales:this.locales,detectable:this.installed ?? fallbackLocales,verified:!!this.installed};
  }
}

export function requireLanguageChanges(previous:RecordingPreferences, next:RecordingPreferences, speech?:SpeechDirectory) {
  const locales = speech?.locales ?? fallbackLocales;
  const before = previous.recognition.selected;
  if (next.recognition.selected.some(locale=>!before.includes(locale) && !locales.includes(locale)) ||
      next.locale!==previous.locale && !locales.includes(next.locale) ||
      (next.subtitleLocale && next.subtitleLocale!=="auto" && next.subtitleLocale!==previous.subtitleLocale && !locales.includes(next.subtitleLocale))) {
    throw new Error("認識言語を選択してください。");
  }
  if (next.translateTo!==previous.translateTo && !locales.includes(next.translateTo)) throw new Error("字幕の設定を確認してください。");
  if (next.recognition.automatic && speech?.detectable && JSON.stringify(next.recognition)!==JSON.stringify(previous.recognition) &&
      !recognitionLocales(speech.detectable,next.recognition).length) {
    throw new Error("自動判定に対応する言語を追加するか、自動判定をオフにしてください。");
  }
}
