import { useEffect, useState } from "react";
import { ArrowUpRight, Mic } from "lucide-react";
import { RecordingSourceFields } from "./RecordingSourceFields";
import { RecordingCaptionFields } from "./RecordingCaptionFields";
import type { PanelClient } from "../contract/api";
import { recordingChoices, type RecordingChoices } from "../contract/recording-preferences";
import type { CanvasDefault, PanelSetup, RecordingSetupRequests } from "../contract/media";
import { CanvasDefaultControl } from "./CanvasDefaultControl";
import type { RequestClient } from "../contract/request";
import { SpeechOptions } from "./SpeechOptions";
import { RecordingInputs } from "./RecordingInputs";
import { language, requestError, translate } from "./language";
import { latestRequest, observeWorkspace } from "./workspace-changes";

type Props = {api:PanelClient; changes:EventTarget; disconnected:boolean; perform:(task:Promise<void>)=>Promise<void>};

export function RecordingSetupPanel({api,changes,disconnected,perform}:Props) {
  return <RecordingSetupFields api={api} changes={changes} disconnected={disconnected} perform={perform} showMeeting={api.showMeeting}/>;
}

export function RecordingSetupFields({api,changes,disconnected,perform,showMeeting}:Omit<Props,"api"> & {
  api:RequestClient<RecordingSetupRequests>; showMeeting?:PanelClient["showMeeting"];
}) {
  const [setup,setSetup]=useState<PanelSetup>();
  const [saving,setSaving]=useState(false);
  const [error,fail]=useState("");
  const [request]=useState(latestRequest);

  useEffect(()=>{
    if (saving) return;
    function load() {
      void request.run(()=>api.recordingSetup({}),value=>{
        setSetup(value);
        fail("");
      },reason=>{
        setSetup(undefined);
        fail(requestError(reason));
      });
    }
    load();
    const stop=observeWorkspace(changes,change=>{if(change.kind==="preferences") load();});
    changes.addEventListener("recordingSetupChanged",load);
    window.addEventListener("focus",load);
    return ()=>{
      stop();
      request.cancel();
      changes.removeEventListener("recordingSetupChanged",load);
      window.removeEventListener("focus",load);
    };
  },[api,changes,request,saving]);

  function update(patch:Partial<RecordingChoices>,canvas?:CanvasDefault) {
    if (!setup || saving) return;
    request.cancel();
    setSaving(true);
    const choices={...recordingChoices(setup),...patch};
    void perform(api.configureRecording({expected:setup,choices,canvas}).then(setSetup)).finally(()=>setSaving(false));
  }

  const locale=setup && new Intl.DisplayNames(language(),{type:"language"}).of(setup.locale.split("-")[0]!);
  if (!showMeeting && setup) return <fieldset className="dock-controls input-picker" disabled={saving || disconnected} aria-label={translate("音声と字幕")}>
    <RecordingSourceFields api={api} open source={setup.source} microphone={setup.microphone} busy={saving}
      change={({source,enabled,microphone})=>{
        if (source==="system") update({source:enabled ? "both" : "mic"});
        else if (!enabled) update({source:"system"});
        else update({source:setup.source==="mic" ? "mic" : "both",microphone:microphone ?? setup.microphone});
      }}/>
    <div className="caption-controls">
      <RecordingCaptionFields enabled={setup.live} toggle={()=>update({live:!setup.live})} locale={setup.subtitleLocale}
        locales={setup.captionLocales} fallback={translate("既定 · {0}",locale ?? "")} change={subtitleLocale=>update({subtitleLocale})}/>
    </div>
    <CanvasDefaultControl setup={setup} changes={changes} update={canvas=>update({},canvas)}/>
  </fieldset>;
  return <div className="panel-idle">
    {error && <p role="alert">{error}<button onClick={()=>changes.dispatchEvent(new Event("recordingSetupChanged"))}>{translate("再試行")}</button></p>}
    {setup && <fieldset disabled={saving || disconnected} aria-label={translate("次の録音から")}>
      <RecordingInputs api={api} settings={setup} update={update}/>
      <label>{translate("ライブ字幕")}<select name="captions" value={setup.live ? setup.subtitleLocale : "off"}
        onChange={event=>update(event.target.value==="off" ? {live:false} : {live:true,subtitleLocale:event.target.value})}>
        <option value="off">{translate("オフ")}</option>
        <option value="">{translate("既定 · {0}",locale ?? "")}</option>
        <SpeechOptions locales={setup.captionLocales}/>
      </select></label>
    </fieldset>}
    {showMeeting && setup && (setup.captureDisplay || setup.liveCanvas || setup.analyzeCaptures) && <small>
      {[setup.captureDisplay && translate("主画面全体を自動撮影"),setup.analyzeCaptures && translate("撮影画像を AI に送信"),
        setup.liveCanvas && translate("発話と撮影画像をライブ Canvas に送信")].filter(Boolean).join(" · ")}
    </small>}
    {showMeeting && <div className="actions">
      <button className="quiet" onClick={()=>perform(showMeeting({}))}>{translate("Dahlia を表示")}<ArrowUpRight/></button>
      <button className="record" disabled={!setup || saving || disconnected} onClick={()=>perform(showMeeting({start:setup}))}><Mic/>{translate("新規録音")}</button>
    </div>}
  </div>;
}
