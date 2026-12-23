import { fallbackLocales, recognitionLocales, speechLocale, type SpeechCatalog } from "../contract/recognition";
import type { RecordingPreferences } from "../contract/recording-preferences";

export class SpeechDirectory {
  private supported?:SpeechCatalog;
  private pending?:Promise<void>;

  constructor(private inspect:()=>Promise<SpeechCatalog>) {}

  get locales() { return this.supported?.locales ?? fallbackLocales; }
  get detectable() { return this.supported?.detectable; }

  async load() {
    if (!this.supported) {
      this.pending ??= this.inspect().then(({locales,detectable})=>{
        if (!Array.isArray(locales) || !locales.length || !locales.every(speechLocale) || !Array.isArray(detectable) ||
            !detectable.every(locale=>locales.includes(locale))) return;
        this.supported = {locales:[...new Set(locales)],detectable:[...new Set(detectable)]};
      }).catch(()=>{}).finally(()=>{this.pending=undefined;});
      await this.pending;
    }
    return {locales:this.locales,detectable:this.supported?.detectable ?? fallbackLocales,verified:!!this.supported};
  }
}

export function requireLanguageChanges(previous:RecordingPreferences, next:RecordingPreferences, speech?:SpeechDirectory) {
  const locales = speech?.locales ?? fallbackLocales;
  const before = previous.recognition.selected;
  if (next.recognition.selected.some(locale=>!before.includes(locale) && !locales.includes(locale)) ||
      next.locale!==previous.locale && !locales.includes(next.locale) ||
      (next.subtitleLocale && next.subtitleLocale!==previous.subtitleLocale && !locales.includes(next.subtitleLocale))) {
    throw new Error("認識言語を選択してください。");
  }
  if (next.translateTo!==previous.translateTo && !locales.includes(next.translateTo)) throw new Error("字幕の設定を確認してください。");
  if (next.recognition.automatic && speech?.detectable && JSON.stringify(next.recognition)!==JSON.stringify(previous.recognition) &&
      !recognitionLocales(speech.detectable,next.recognition).length) {
    throw new Error("自動判定に対応する言語を追加するか、自動判定をオフにしてください。");
  }
}
