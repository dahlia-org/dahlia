import { createEffect, createMemo, createSignal, For, onCleanup, Show, untrack } from "solid-js";
import { AudioLines, ChevronDown, Mic, Square } from "@lucide/solid";
import type { DeviceRequests } from "../../contract/media";
import { microphoneTestSeconds, type MicrophoneTestRequests, type MicrophoneTestStatus, type TestInput } from "../../contract/microphone-test";
import type { RequestClient } from "../../contract/request";
import { requestError } from "../language-core";
import { createLanguage, createTranslator } from "../language";
import { createMicrophones } from "../RecordingControls";
import { MicrophoneOptions } from "./MicrophoneOptions";
import "./microphone-test.css";

type Props={
  api:RequestClient<MicrophoneTestRequests & Pick<DeviceRequests,"microphones"|"openPrivacy">>;
  settings:TestInput;blocked:boolean;
};

export function MicrophoneTest(props:Props) {
  const [expanded,expand]=createSignal(false);
  const t=createTranslator();
  return <div class="mic-test" data-setting="microphoneTest">
    <button type="button" aria-expanded={expanded() ? "true":"false"} onClick={()=>expand(!expanded())}>
      <AudioLines/>{t("マイクと音声認識のテスト")}<ChevronDown/>
    </button>
    <Show when={expanded() && props.settings.locale} keyed>{locale=>
      <TestPanel api={props.api} settings={{microphone:props.settings.microphone,locale}} blocked={props.blocked}/>}
    </Show>
  </div>;
}

type Session={id:string;started:Promise<void>;timer?:ReturnType<typeof setTimeout>};

function TestPanel(props:Props) {
  const {api}=props;
  const t=createTranslator(),language=createLanguage();
  const {devices,failed}=createMicrophones(api);
  const [microphone,select]=createSignal(untrack(()=>props.settings.microphone));
  const [status,show]=createSignal<MicrophoneTestStatus>();
  const [error,report]=createSignal("");
  const [stopping,lock]=createSignal(false);
  let current:Session|undefined;
  const running=()=>!!status()?.remaining;
  const disconnected=()=>!!microphone() && !!devices() && !devices()!.some(device=>device.id===microphone());
  const locale=createMemo(()=>new Intl.DisplayNames(language(),{type:"language"}).of(props.settings.locale) ?? props.settings.locale);
  const state=()=>props.blocked ? t("録音と文字起こしを完了してください。") : status()?.failure ? "" : running() ?
    status()?.input ? t("話してみてください") : t("マイクを準備中…") : status() ? t("テスト終了") : "";

  function release() {
    const session=current;
    if (!session) return;
    current=undefined;
    clearTimeout(session.timer);
    return session.started.then(()=>api.stopMicrophoneTest({id:session.id}),()=>{});
  }
  function clear() {
    void release()?.catch(()=>{});
    show(undefined);report("");
  }
  window.addEventListener("pagehide",clear);
  onCleanup(()=>{window.removeEventListener("pagehide",clear);void release()?.catch(()=>{});});
  createEffect(()=>props.blocked,blocked=>{if (blocked) clear();});
  async function refresh(session:Session) {
    try {
      const snapshot=await api.microphoneTestStatus({id:session.id});
      if (session!==current) return;
      if (!snapshot?.remaining) {
        current=undefined;
        show(last=>snapshot ?? (last && {...last,remaining:0}));
      } else {
        show(snapshot);
        session.timer=setTimeout(()=>void refresh(session),125);
      }
    } catch (reason) {
      if (session===current) {clear();report(requestError(reason));}
    }
  }
  async function toggle() {
    if (stopping()) return;
    report("");
    if (current) {
      lock(true);
      try {await release();}
      catch (reason) {report(requestError(reason));}
      finally {show(last=>last && {...last,remaining:0});lock(false);}
      return;
    }
    if (props.blocked || disconnected()) return;
    const id=crypto.randomUUID();
    const session={id,started:api.startMicrophoneTest({id,microphone:microphone(),locale:props.settings.locale})};
    current=session;
    show({remaining:microphoneTestSeconds});
    try {
      await session.started;
      if (current===session) void refresh(session);
    } catch (reason) {
      if (current===session) {current=undefined;show(undefined);report(requestError(reason));}
    }
  }
  return <div class="mic-test-panel">
    <small>{t("マイクだけを最長 {0} 秒テストします。音声と認識結果は保存せず、録音設定も変更しません。",microphoneTestSeconds)}</small>
    <div class="mic-test-controls">
      <select aria-label={t("テストするマイク")} disabled={running() || stopping()}
        onChange={event=>{clear();select(event.currentTarget.value);}}>
        <MicrophoneOptions devices={devices()} selected={microphone()}/>
      </select>
      <button type="button" class="mic-test-action" data-running={running() ? "true":"false"} disabled={stopping() || (!running() && (props.blocked || disconnected()))}
        onClick={()=>void toggle()}>
        {running() ? <><Square/>{t("テストを停止")}</> : <><Mic/>{t("テストを開始")}</>}
      </button>
    </div>
    {failed() && <small>{t("入力機器一覧を取得できませんでした。")}</small>}
    <div class="mic-test-state"><span aria-live="polite">{state()}</span><span>{locale()}{running() && " · "+t("残り {0} 秒",status()!.remaining)}</span></div>
    <Show when={status()?.failure==="permission"}><div class="mic-test-permission">
      <span role="alert">{t("マイクへのアクセスを許可してください。")}</span>
      <button type="button" onClick={()=>void api.openPrivacy({pane:"microphone"}).catch(()=>report(t("システム設定を開けませんでした。")))}>{t("設定を開く")}</button>
    </div></Show>
    <Show when={error() || status()?.failure==="input"}><span role="alert">{error() || t("入力機器の接続を確認して、もう一度テストしてください。")}</span></Show>
    <Show when={!status()?.failure && status()}>{snapshot=>
      <><TestReadout status={snapshot()}/>
        {!running() && <button type="button" class="clear-test" onClick={clear}>{t("結果を消去")}</button>}
      </>}
    </Show>
  </div>;
}

function Level(props:{title:string;value:number}) {
  return <div class="test-level"><span>{props.title}</span><meter aria-label={props.title} min={0} max={100} value={props.value}/><span>{props.value}%</span></div>;
}

function TestReadout(props:{status:MicrophoneTestStatus}) {
  const t=createTranslator(),language=createLanguage();
  const format=(rate:number,channels:number)=>`${rate.toLocaleString(language())} Hz · ${channels} ch`;
  const level=()=>Math.max(0,...(props.status.input?.levels ?? []));
  return <>
    <Level title={t("入力レベル")} value={props.status.remaining ? level() : 0}/>
    <div class="mic-test-text" data-empty={props.status.text ? "false":"true"}>{props.status.text || t(props.status.remaining ? "認識した言葉がここに表示されます。" : "音声を認識できませんでした。")}</div>
    <Show when={props.status.recognition}><small role="alert">{t(props.status.recognition==="unavailable" ? "この言語を認識できません。Mac の音声認識言語を確認してください。" : "音声認識が中断しました。もう一度テストしてください。")}</small></Show>
    <Show when={props.status.input}>{input=><details><summary>{t("入力の詳細")} · {props.status.device}</summary>
      <dl>
        <dt>{t("入力形式")}</dt><dd>{format(input().sampleRate,input().levels.length)}</dd>
        <Show when={props.status.recognitionFormat}>{info=><><dt>{t("認識形式")}</dt><dd>{format(info().sampleRate,info().channels)}</dd></>}</Show>
        <dt>{t("受信バッファ数")}</dt><dd>{input().buffers}</dd>
        {input().latencyMs!==undefined && <><dt>{t("入力の遅延")}</dt><dd>{input().latencyMs} ms</dd></>}
      </dl>
      <Show when={input().levels.length>1}><For each={input().levels} keyed={false}>{(value,index)=>
        <Level title={"Ch "+(index+1)} value={props.status.remaining ? value() : 0}/>}
      </For></Show>
      <small>{t("マイクの入力音をそのまま測定します。エコー抑制は対象の録音を文字起こしするときに行います。")}</small>
    </details>}</Show>
  </>;
}
