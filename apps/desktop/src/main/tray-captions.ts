import type { RecordingControls, RecordingJob } from "../contract/media";
import type { ShellLanguage } from "./shell-language";

export function captionMenu(job:RecordingJob | undefined, {language,text}:Pick<ShellLanguage,"language" | "text">) {
  if (job?.phase!=="recording" || !job.captionControl) return;
  const {revision,pending}=job.captionControl;
  const names=new Intl.DisplayNames(language(),{type:"language"});
  const submenu=[null,...job.captionControl.locales].map(locale=>{
    const checked=locale===(job.captionLocale ?? null);
    return {type:"normal" as const, label:locale==="auto" ? text("自動判定") : locale ? names.of(locale) ?? locale : text("字幕をオフ"),
      action:`caption-language:${revision}:${locale ?? "off"}`,checked,enabled:!pending && !checked};
  });
  return {type:"normal" as const,label:text(pending ? "字幕を切り替え中…" : "字幕言語 · 今回のみ"),submenu};
}

export function captionSelection(job:RecordingJob | undefined, action:string): RecordingControls["changeCaptions"]["params"] | undefined {
  if (job?.phase!=="recording" || !job.captionControl || job.captionControl.pending) return;
  const expected=job.captionControl.revision;
  const prefix=`caption-language:${expected}:`;
  if (!action?.startsWith(prefix)) return;
  const value=action.slice(prefix.length);
  const locale=value==="off" ? null : value;
  if (locale===(job.captionLocale ?? null) || (locale!==null && !job.captionControl.locales.includes(locale))) return;
  return {recording:job.recording,expected,locale};
}
