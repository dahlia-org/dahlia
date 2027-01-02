import { createSignal, For, onCleanup, Show, untrack } from "solid-js";
import { AudioLines, Captions, ChevronDown, ChevronUp, Info, Languages, LayoutDashboard, Mic, Monitor, RotateCcw, Square } from "@lucide/solid";
import type { Client } from "../contract/api";
import type { AudioInput, RecordingJob } from "../contract/media";
import { createLanguage, createTranslator } from "./language";
import { requestSetting } from "./setting-request";
import { requestError } from "./language-core";
import { elapsed, phases } from "./time";
import { LiveInputs, CaptureTarget } from "./RecordingControls";
import { clocks } from "./visible-clock";

export function recordingPreview<T>(read:()=>Promise<T>,interval:number) {
  const [value,set]=createSignal<T>();
  let closed=false,pending=false,timer:ReturnType<typeof setTimeout>;
  async function poll() {
    clearTimeout(timer);
    if (closed || pending || document.hidden) return;
    pending=true;
    try {
      const next=await read();
      if (!closed && !document.hidden) set(()=>next);
    } catch {if (!closed) set(undefined);}
    finally {
      pending=false;
      if (!closed && !document.hidden) timer=setTimeout(poll,interval);
    }
  }
  document.addEventListener("visibilitychange",poll);
  onCleanup(()=>{closed=true;clearTimeout(timer);document.removeEventListener("visibilitychange",poll);});
  untrack(()=>void poll());
  return value;
}

export function CheckAccess(props:{changes:EventTarget}) {
  const t=createTranslator();
  return <button onClick={event=>void requestSetting(props.changes,{page:"permissions"},event.currentTarget)}>{t("アクセス権を確認")}</button>;
}

export type Controls={job?:RecordingJob;busy:boolean;stop:()=>void;open:(id:string)=>void};
export function RecordButton(props:Controls & {id:string;start:()=>void}) {
  const t=createTranslator();
  return <Show when={props.job} fallback={
    <button class="record" id="action" aria-keyshortcuts="Meta+Shift+R" disabled={props.busy} onClick={props.start}>
      <Mic/>{t("録音を開始")}
    </button>}>{job=>
    <Show when={job().phase!=="transcribing"}>
      <Show when={job().meeting===props.id} fallback={
        <button class="record-elsewhere" onClick={()=>props.open(job().meeting)}>
          <AudioLines/>{t(job().phase==="recording" ? "別のミーティングで録音中" : "録音先のミーティングを開く")}
        </button>}>
        <button class="record stop" disabled={props.busy || job().phase!=="recording"} onClick={props.stop}>
          <Square/>{t(job().phase==="recording" ? "録音を停止" : phases[job().phase])}
        </button>
      </Show>
    </Show>}
  </Show>;
}

function Timer(props:{started:number}) {
  const [now,tick]=createSignal(clocks.second.read());
  onCleanup(clocks.second.subscribe(()=>tick(clocks.second.read())));
  return <time>{elapsed(now()-props.started)}</time>;
}

type DockProps=Controls & {api:Parameters<typeof LiveInputs>[0]["api"] & Pick<Client,"cancel"|"inputLevels"|"resumeInput"|"changeCaptions"|"liveCanvas">;job:RecordingJob;title?:string;floating:boolean};
function Meters(props:DockProps) {
  const {api}=props;
  const levels=recordingPreview(()=>api.inputLevels({recording:props.job.recording}),100);
  const t=createTranslator();
  function meter(source:AudioInput) {
    const mic=source==="mic",label=()=>t(mic ? "マイクの入力レベル" : "Mac の音声レベル");
    const level=()=>levels()?.[source];
    return <Show when={props.job.source==="both" || props.job.source===source}>
      <span class="input-meter" aria-description={label()}>
        {mic ? <Mic/> : <Monitor/>}{props.job.source==="both" ? mic ? t("マイク") : "Mac" : t(mic ? "マイクのみ" : "Mac の音声のみ")}
        <span role="meter" aria-label={label()} aria-valuemin={0} aria-valuemax={100} aria-valuenow={level() ?? 0}
          aria-valuetext={level()===undefined ? t("入力を待っています") : undefined} data-source={source}>
          <span style={{transform:"scaleX("+(level() ?? 0)/100+")"}}/>
        </span>
      </span>
    </Show>;
  }
  return <div class="input-levels"><Show when={!props.job.source}>{t("入力停止")}</Show>{meter("mic")}{meter("system")}</div>;
}

function LiveCanvasControl(props:{job:RecordingJob;busy:boolean;change:(enabled:boolean)=>void}) {
  const t=createTranslator();
  const [confirm,ask]=createSignal(false);
  const [help,explain]=createSignal(false);
  const enabled=()=>!!props.job.canvasThread;
  const unavailable=()=>!enabled() && !props.job.liveDraft;
  return <Show when={confirm() && !enabled() && props.job.liveDraft} fallback={
    <div class="canvas-switch">
      <label><LayoutDashboard/>{t("Canvas の更新")}
        <input type="checkbox" role="switch" name="liveCanvas" checked={enabled()} disabled={props.busy || unavailable()}
          onChange={event=>{
            event.currentTarget.checked=enabled();
            if (enabled()) props.change(false);
            else ask(true);
          }}/>
      </label>
      <Show when={unavailable()}>
        <button class="canvas-help" aria-label={t("Canvas を更新できない理由")} aria-expanded={help() ? "true" : "false"}
          onClick={()=>explain(!help())}><Info/></button>
        <Show when={help()}><small>{t("次の録音前に初版の保存を有効にしてください")}</small></Show>
      </Show>
    </div>
  }>
    <div class="canvas-confirm" role="group" aria-label={t("ライブ Canvas の確認")}>
      {t("録音開始からの確定発話、今後の撮影画像、現在の Canvas を画像認識モデルに送信します。")}
      <div>
        <button disabled={props.busy} onClick={()=>{ask(false);props.change(true);}}>{t("送信を開始")}</button>
        <button onClick={()=>ask(false)}>{t("キャンセル")}</button>
      </div>
    </div>
  </Show>;
}

export function RecordingDock(props:DockProps) {
  const t=createTranslator(),language=createLanguage();
  const [expanded,expand]=createSignal(untrack(()=>!props.floating));
  const [busy,lock]=createSignal(false);
  const [error,fail]=createSignal("");
  const live=()=>props.job.phase==="recording";
  const status=()=>t(phases[props.job.phase]);
  const inputBusy=()=>busy() || !!props.job.inputs?.pending || !!props.job.recovery?.pending;
  let pending=false;
  async function act(task:()=>Promise<void>) {
    if (pending) return;
    pending=true;lock(true);fail("");
    try {await task();} catch (reason) {fail(requestError(reason));}
    finally {pending=false;lock(false);}
  }
  const locale=()=>props.job.captionLocale ?? props.job.resumeCaptionLocale;
  const name=(code:string)=>new Intl.DisplayNames(language(),{type:"language"}).of(code);
  function change(locale:string|null,resumeOnly=false) {
    const {recording,captionControl}=props.job;
    if (captionControl && !captionControl.pending) void act(()=>props.api.changeCaptions({recording,expected:captionControl.revision,locale,resumeOnly}));
  }
  return <div class="audio-dock" data-floating={props.floating ? "true" : "false"}>
    <section class="recording-dock" aria-label={status()}>
      <div class="dock-heading">
        <button class="dock-meeting" onClick={()=>props.open(props.job.meeting)} aria-label={t("{0}の会議へ",status())}>
          <span class="dock-status"><span role="status">{status()}</span>
            <Show when={live() && props.job.started!==undefined}><Timer started={props.job.started!}/></Show>
          </span>
          <span class="truncate">{props.title || t("会議を開く")}</span>
        </button>
        <Show when={props.job.phase==="transcribing"}>
          <button class="cancel-transcription" disabled={busy() || props.busy} aria-label={t("文字起こしを中止")}
            onClick={()=>act(()=>props.api.cancel({recording:props.job.recording}))}>{t("中止")}</button>
        </Show>
        <Show when={live()}>
          <button id="action" class="record stop" disabled={props.busy} onClick={props.stop}><Square fill="currentColor"/>{t("停止")}</button>
          <button class="dock-expand" aria-expanded={expanded() ? "true" : "false"} onClick={()=>expand(!expanded())}
            aria-label={t(expanded() ? "録音操作を畳む" : "録音操作を表示")}>{expanded() ? <ChevronDown/> : <ChevronUp/>}</button>
        </Show>
      </div>
      <Show when={error()}><p role="alert">{error()}</p></Show>
      <Show when={live()}>
        <Show when={props.job.recovery} fallback={<Show when={props.job.inputGap && props.job.source==="both"}>
          <div class="input-restored" role="status">{t("両方を録音中 · 中断した区間があります")}</div></Show>}>{gap=>
          <div class="input-recovery">
            <span role="status">{t(gap().source==="mic" ? "Mac の音声のみ録音中" : "マイクのみ録音中")}</span>
            <button disabled={busy() || gap().pending || !!props.job.inputs?.pending}
              onClick={()=>act(()=>props.api.resumeInput({recording:props.job.recording,interruption:gap().id}))}>
              <RotateCcw/>{t(gap().pending ? "再開中…" : gap().source==="mic" ? "マイクを再開" : "Mac の音声を再開")}
            </button>
          </div>}
        </Show>
        <Meters {...props}/>
        <Show when={expanded()}>
          <div class="dock-controls input-picker" aria-busy={inputBusy() ? "true" : "false"}>
            <Show when={props.job.inputs}><LiveInputs api={props.api} job={props.job} act={act} disabled={inputBusy()}/></Show>
            <Show when={props.job.automatic?.id ?? "off"} keyed>{_id=>
              <CaptureTarget api={props.api} job={props.job} act={act} disabled={busy()}/>}</Show>
            <Show when={props.job.captionControl}>{control=><div class="caption-controls">
              <label class="caption-switch"><Captions/>{t("ライブ字幕")}
                <input name="liveCaptionEnabled" type="checkbox" role="switch" checked={!!props.job.captionLocale}
                  disabled={busy() || control().pending || !props.job.resumeCaptionLocale} onChange={event=>{
                    event.currentTarget.checked=!!props.job.captionLocale;
                    change(props.job.captionLocale ? null : props.job.resumeCaptionLocale!);
                  }}/>
              </label>
              <label class="caption-language"><Languages/><span>{locale() ? name(locale()!) : t("オフ")}</span><ChevronDown/>
                <select name="liveCaptions" aria-label={t("字幕言語 · 今回の録音のみ")} disabled={busy() || control().pending}
                  onChange={event=>{
                    const value=event.currentTarget.value;
                    event.currentTarget.value=locale() ?? "";
                    change(value,!props.job.captionLocale);
                  }}>
                  <For each={control().locales}>{code=><option value={code} selected={locale()===code}>{name(code)}</option>}</For>
                </select>
              </label>
            </div>}</Show>
            <LiveCanvasControl job={props.job} busy={busy()} change={enabled=>act(()=>props.api.liveCanvas({recording:props.job.recording,enabled}))}/>
          </div>
        </Show>
      </Show>
    </section>
  </div>;
}
