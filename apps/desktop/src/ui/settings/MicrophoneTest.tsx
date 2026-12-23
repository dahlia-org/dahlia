import { useState } from "react";
import { AudioLines, ChevronDown, Mic, Square } from "lucide-react";
import type { DeviceRequests } from "../../contract/media";
import { microphoneTestSeconds, type MicrophoneTestRequests, type MicrophoneTestStatus, type TestInput } from "../../contract/microphone-test";
import type { RequestClient } from "../../contract/request";
import { language, translate } from "../language";
import { MicrophoneOptions, useMicrophones } from "../MicrophoneOptions";
import { useMicrophoneTest } from "./use-microphone-test";
import "./microphone-test.css";

type Props = {
  api:RequestClient<MicrophoneTestRequests & Pick<DeviceRequests,"microphones"|"openPrivacy">>;
  settings:TestInput;
  blocked:boolean;
};

export function MicrophoneTest(props:Props) {
  const [expanded,expand]=useState(false);
  return <div className="mic-test" data-setting="microphoneTest">
    <button type="button" aria-expanded={expanded} onClick={()=>expand(!expanded)}>
      <AudioLines/>{translate("マイクと音声認識のテスト")}<ChevronDown/>
    </button>
    {expanded && <TestPanel {...props}/>}
  </div>;
}

function TestPanel({api,settings,blocked}:Props) {
  const {devices,failed}=useMicrophones(api);
  const [microphone,select]=useState(settings.microphone);
  const {status,error,stopping,start,stop,clear}=useMicrophoneTest(api,blocked);
  const [privacyError,report]=useState(false);
  const running=!!status?.remaining;
  const disconnected=microphone && devices && !devices.some(device=>device.id===microphone);
  const locale=new Intl.DisplayNames(language(),{type:"language"}).of(settings.locale) ?? settings.locale;
  const state=blocked ? translate("録音と文字起こしを完了してください。") : status?.failure ? "" : running ?
    status?.input ? translate("話してみてください") : translate("マイクを準備中…") : status ? translate("テスト終了") : "";
  return <div className="mic-test-panel">
    <small>{translate("マイクだけを最長 {0} 秒テストします。音声と認識結果は保存せず、録音設定も変更しません。",microphoneTestSeconds)}</small>
    <div className="mic-test-controls">
      <select aria-label={translate("テストするマイク")} value={microphone} disabled={running || stopping}
        onChange={event=>{clear();select(event.target.value);report(false);}}>
        <MicrophoneOptions devices={devices} selected={microphone}/>
      </select>
      <button type="button" className="mic-test-action" data-running={running} disabled={stopping || (!running && (blocked || !!disconnected))}
        onClick={()=>{report(false);if (running) void stop();else start({microphone,locale:settings.locale});}}>
        {running ? <><Square/>{translate("テストを停止")}</> : <><Mic/>{translate("テストを開始")}</>}
      </button>
    </div>
    {failed && <small>{translate("入力機器一覧を取得できませんでした。")}</small>}
    <div className="mic-test-state"><span aria-live="polite">{state}</span><span>{locale}{running && ` · ${translate("残り {0} 秒",status.remaining)}`}</span></div>
    {status?.failure==="permission" && <div className="mic-test-permission">
      <span role="alert">{translate("マイクへのアクセスを許可してください。")}</span>
      <button type="button" onClick={()=>void api.openPrivacy({pane:"microphone"}).catch(()=>report(true))}>{translate("設定を開く")}</button>
    </div>}
    {(error || privacyError || status?.failure==="input") && <span role="alert">{error || (privacyError ? translate("システム設定を開けませんでした。") : translate("入力機器の接続を確認して、もう一度テストしてください。"))}</span>}
    {status && !status.failure && <TestReadout status={status}/>}
    {!running && status && !status.failure && <button type="button" className="clear-test" onClick={clear}>{translate("結果を消去")}</button>}
  </div>;
}

function Level({title,value}:{title:string;value:number}) {
  return <div className="test-level"><span>{title}</span><meter aria-label={title} min={0} max={100} value={value}/><span>{value}%</span></div>;
}

function TestReadout({status:{input,device,remaining,recognition,recognitionFormat,text}}:{status:MicrophoneTestStatus}) {
  const level=Math.max(0,...(input?.levels ?? []));
  const format=(rate:number,channels:number)=>`${rate.toLocaleString(language())} Hz · ${channels} ch`;
  return <>
    <Level title={translate("入力レベル")} value={remaining ? level : 0}/>
    <div className="mic-test-text" data-empty={!text}>{text || (remaining ? translate("認識した言葉がここに表示されます。") : translate("音声を認識できませんでした。"))}</div>
    {recognition && <small role="alert">{recognition==="unavailable" ? translate("この言語を認識できません。Mac の音声認識言語を確認してください。") : translate("音声認識が中断しました。もう一度テストしてください。")}</small>}
    {input && <details><summary>{translate("入力の詳細")} · {device}</summary>
      <dl>
        <dt>{translate("入力形式")}</dt><dd>{format(input.sampleRate,input.levels.length)}</dd>
        {recognitionFormat && <><dt>{translate("認識形式")}</dt><dd>{format(recognitionFormat.sampleRate,recognitionFormat.channels)}</dd></>}
        <dt>{translate("受信バッファ数")}</dt><dd>{input.buffers}</dd>
        {input.latencyMs!==undefined && <><dt>{translate("入力の遅延")}</dt><dd>{input.latencyMs} ms</dd></>}
      </dl>
      {input.levels.length>1 && input.levels.map((value,index)=><Level key={index} title={`Ch ${index+1}`} value={remaining ? value : 0}/>)}
      <small>{translate("マイクの入力音をそのまま測定します。エコー抑制は対象の録音を文字起こしするときに行います。")}</small>
    </details>}
  </>;
}
