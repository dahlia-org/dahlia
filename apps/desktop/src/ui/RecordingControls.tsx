import { createEffect, createMemo, createSignal, For, Show } from "solid-js";
import { ArrowUpRight, AudioLines, Check, ChevronsUpDown, Info, Mic, Monitor, X } from "@lucide/solid";
import { Popover } from "../../lib/components/ui/popover";
import type { Client } from "../contract/api";
import type { CaptureWindow, InputSelection, Microphone, MicrophoneRequests, RecordingJob, WindowTarget } from "../contract/media";
import { requestError } from "./language-core";
import { createTranslator } from "./language";
import { latestRequest } from "./workspace-changes";

type Props={
  api:Pick<Client,keyof MicrophoneRequests|"changeInput"|"captureWindows"|"startAutomatic"|"stopAutomatic">;
  job:RecordingJob;disabled:boolean;act:(request:()=>Promise<void>)=>void;
};

export function createMicrophones(api:Pick<Client,"microphones">) {
  const [devices,list]=createSignal<Microphone[]>();
  const [failed,fail]=createSignal(false);
  const request=latestRequest();
  const refresh=()=>request.run(()=>api.microphones({}),result=>{list(result);fail(false);},()=>{list(undefined);fail(true);});
  createEffect(()=>true,()=>{
    void refresh();
    window.addEventListener("focus",refresh);
    return ()=>{request.cancel();window.removeEventListener("focus",refresh);};
  });
  return {devices,failed,refresh};
}

export function LiveInputs(props:Props) {
  const t=createTranslator();
  const {api}=props;
  const {devices,failed,refresh}=createMicrophones(api);
  const mic=()=>props.job.source!=="system";
  const system=()=>props.job.source!=="mic";
  const selected=()=>props.job.inputs?.microphone ?? "";
  const value=()=>mic() ? "device:"+selected() : "off";
  const device=createMemo(()=>devices()?.find(item=>selected() ? item.id===selected() : item.isDefault));
  function change(input:InputSelection) {
    const {recording,inputs}=props.job;
    if (!inputs || props.disabled || !input.enabled && props.job.source!=="both") return;
    props.act(()=>api.changeInput({recording,expected:inputs.revision,...input}));
  }
  return <>
    <div class="microphone-field"><label><Mic/>{t("マイク")}
      <select name="liveMicrophone" disabled={props.disabled} onChange={event=>{
        const next=event.currentTarget.value;
        event.currentTarget.value=value();
        if (next!==value()) change(next==="off" ? {source:"mic",enabled:false} :
          {source:"mic",enabled:true,microphone:next.slice("device:".length)});
      }}>
        <option value="off" disabled={!system()} selected={!mic()}>{t("オフ")}</option>
        <option value="device:" selected={mic() && !selected()}>{t("システムのデフォルト")}</option>
        <Show when={mic() && selected() && !device()}>
          <option disabled selected value={value()}>{t(devices() ? "指定した機器（未接続）" : "選択中のマイク")}</option>
        </Show>
        <For each={devices()}>{item=><option value={"device:"+item.id} selected={mic() && selected()===item.id}>{item.name}</option>}</For>
      </select>
    </label>
      <Show when={mic() && device()?.builtInVolume && JSON.stringify([selected(),device()!.id])} keyed>{_key=>
        <Volume api={api} device={device()!} useDefault={!selected()} disabled={props.disabled} refresh={refresh}/>}
      </Show>
    </div>
    <label><Monitor/>{t("Mac の音声")}
      <input name="liveSystem" type="checkbox" role="switch" checked={system()} disabled={props.disabled || !mic()}
        onChange={event=>{
          const enabled=event.currentTarget.checked;
          event.currentTarget.checked=system();
          change({source:"system",enabled});
        }}/>
    </label>
    <Show when={failed()}><p role="alert">{t("入力機器一覧を取得できませんでした。")}
      <button onClick={refresh}>{t("再試行")}</button></p></Show>
  </>;
}

export function Volume(props:{api:Pick<Client,keyof MicrophoneRequests>;device:Microphone;useDefault:boolean;disabled:boolean;refresh:()=>Promise<void>}) {
  const t=createTranslator(),scope=crypto.randomUUID();
  const [opened,toggle]=createSignal(false);
  const [draft,edit]=createSignal<{base:number;percent:number}>();
  const [error,fail]=createSignal("");
  const [busy,lock]=createSignal(false);
  const expected=()=>props.device.builtInVolume?.value;
  const current=()=>Math.round(expected()!*100);
  const percent=()=>draft() && draft()!.base===expected() ? draft()!.percent : current();
  const adjustable=()=>props.device.builtInVolume?.adjustable && expected()!==undefined;
  const title=()=>t("内蔵マイクの入力音量");
  async function apply() {
    const base=expected();
    if (base===undefined || !adjustable() || busy() || props.disabled || percent()===current()) return;
    lock(true);fail("");
    try {await props.api.setInputVolume({id:props.device.id,useDefault:props.useDefault,expected:base,value:percent()/100});}
    catch {fail(t("入力音量を変更できませんでした。現在の値を確認してください。"));}
    finally {await props.refresh();edit(undefined);lock(false);}
  }
  return <Popover label={title()} triggerClass="volume-trigger" disabled={props.disabled} trigger={<AudioLines/>}
    class="microphone-volume" align="end" initial="input:enabled,.sound-settings"
    onOpenChange={open=>{toggle(open);edit(undefined);fail("");if (open) void props.refresh();}}>
    {close=><>
      <div class="volume-title"><strong>{title()}</strong><button type="button" aria-label={t("閉じる")} onClick={close}><X/></button></div>
      <Show when={opened() && expected()!==undefined}>
        <div class="volume-level">
          <input type="range" ref={input=>queueMicrotask(()=>input.focus({preventScroll:true}))} min="0" max="100" step="1" value={percent()} disabled={!adjustable() || props.disabled || busy()}
            aria-label={title()} aria-valuetext={percent()+"%"} aria-describedby={scope}
            onInput={e=>edit({base:expected()!,percent:e.currentTarget.valueAsNumber})}/>
          <output>{percent()}%</output>
        </div>
      </Show>
      <p id={scope}>{t(adjustable() ? "Mac 全体の入力音量が変わります。" : "このマイクの入力音量は変更できません。")}</p>
      <Show when={error()}><p role="alert">{error()}</p></Show>
      <div class="volume-actions">
        <button type="button" class="sound-settings" onClick={()=>void props.api.openSoundInput({}).catch(()=>fail(t("システム設定を開けませんでした。")))}>
          {t("サウンド設定")}<ArrowUpRight/></button>
        <Show when={adjustable()}><button type="button" class="apply-volume" aria-busy={busy() ? "true" : "false"} disabled={props.disabled || busy() || percent()===current()}
          onClick={apply}>{t(busy() ? "変更中…" : "変更を適用")}</button></Show>
      </div>
    </>}
  </Popover>;
}

const windowKey=({pid,id}:WindowTarget)=>pid+":"+id;

export function CaptureTarget(props:Props) {
  const t=createTranslator();
  const [open,toggle]=createSignal(false);
  const [windows,list]=createSignal<CaptureWindow[]>([]);
  const [status,report]=createSignal<string>();
  const {api}=props;
  const recording=createMemo(()=>props.job.recording);
  const activeWindow=createMemo(()=>props.job.automatic?.window && windowKey(props.job.automatic.window));
  const selected=createMemo(()=>activeWindow() ?? props.job.automatic?.target ?? "off");
  const name=()=>selected()==="off" ? t("未設定") : selected()==="display" ? t("主画面全体") :
    selected()==="selecting" ? t("ウィンドウを確認中…") : windows().find(item=>windowKey(item)===selected())?.name ?? t("ウィンドウ");
  createEffect(()=>[open(),activeWindow(),recording()] as const,([opening,target,id])=>{
    if (!opening && !target) return;
    let active=true;
    report(undefined);
    void api.captureWindows({recording:id}).then(items=>{if (active) {list(items);report("");}},
      reason=>{if (active) {list([]);report(requestError(reason));}});
    return ()=>{active=false;};
  });
  function choose(target:"off"|"display"|CaptureWindow) {
    const {recording,automatic}=props.job;
    if (props.disabled || selected()===(typeof target==="string" ? target : windowKey(target))) return;
    if (target==="off") {
      if (automatic) props.act(()=>api.stopAutomatic({recording,capture:automatic.id}));
    } else {
      props.act(()=>api.startAutomatic({recording,expected:automatic?.id,target:target==="display" ? target : {id:target.id,pid:target.pid}}));
    }
  }
  return <div class="capture-target">
    <Monitor/>{t("画面")}
    <Popover label={t("自動スクリーンショット")} trigger={<Info/>} class="capture-help">
      {()=><>
        <p>{t("対象を選ぶと自動撮影が始まります。「未設定」で停止します。")}</p>
        <p>{t("通知やほかのアプリを含む主画面全体が保存されます。")}</p>
        <p>{t("選んだウィンドウを閉じても、主画面全体の撮影には切り替わりません。")}</p>
      </>}
    </Popover>
    <Popover label={t("撮影対象を選択")} description={name()} triggerClass="capture-choice" disabled={props.disabled}
      trigger={<><span class="truncate">{name()}</span><ChevronsUpDown/></>} menu class="capture-menu" align="end" onOpenChange={toggle}>
      {close=>{
        function item(target:"off"|"display"|CaptureWindow,label:string) {
          const checked=()=>selected()===(typeof target==="string" ? target : windowKey(target));
          return <button role="menuitemradio" tabindex={-1} aria-checked={checked() ? "true" : "false"}
            onClick={()=>{close();choose(target);}}>
            <Show when={checked()}><span><Check/></span></Show><span class="truncate">{label}</span>
          </button>;
        }
        return <>
          <Show when={props.job.canvasThread}><div>{t("新しい画像はライブ Canvas にも送信されます。")}</div></Show>
          <Show when={props.job.analyzeCaptures}><div>{t("撮影画像を AI に送信")}</div></Show>
          {item("off",t("未設定"))}
          <div role="separator"/>
          {item("display",t("主画面全体"))}
          <div role="separator"/>
          <Show when={status()===""} fallback={<div role="status">{status() ?? t("ウィンドウを確認中…")}</div>}>
            <For each={windows()}>{window=>item(window,window.name)}</For>
          </Show>
        </>;
      }}
    </Popover>
  </div>;
}
