import { useEffect, useState } from "react";
import { ArrowUpRight, Mic } from "lucide-react";
import type { PanelClient } from "../contract/api";
import { recordingChoices, type RecordingChoices } from "../contract/recording-preferences";
import type { PanelSetup } from "../contract/media";
import { SpeechOptions } from "./SpeechOptions";
import { RecordingInputs } from "./RecordingInputs";
import { language, requestError, translate } from "./language";
import { latestRequest, observeWorkspace } from "./workspace-changes";

type Props = {api:PanelClient; changes:EventTarget; disconnected:boolean; perform:(task:Promise<void>)=>Promise<void>};

export function RecordingSetupPanel({api,changes,disconnected,perform}:Props) {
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

  function update(patch:Partial<RecordingChoices>) {
    if (!setup || saving) return;
    request.cancel();
    setSaving(true);
    const choices={...recordingChoices(setup),...patch};
    void perform(api.configureRecording({expected:setup,choices}).then(setSetup)).finally(()=>setSaving(false));
  }

  const locale=setup && new Intl.DisplayNames(language(),{type:"language"}).of(setup.locale.split("-")[0]!);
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
    {setup && (setup.captureDisplay || setup.liveCanvas || setup.analyzeCaptures) && <small>
      {[setup.captureDisplay && translate("主画面全体を自動撮影"),setup.analyzeCaptures && translate("撮影画像を AI に送信"),
        setup.liveCanvas && translate("発話と撮影画像をライブ Canvas に送信")].filter(Boolean).join(" · ")}
    </small>}
    <div className="actions">
      <button className="quiet" onClick={()=>perform(api.showMeeting({}))}>{translate("Dahlia を表示")}<ArrowUpRight/></button>
      <button className="record" disabled={!setup || saving || disconnected} onClick={()=>perform(api.showMeeting({start:setup}))}><Mic/>{translate("新規録音")}</button>
    </div>
  </div>;
}
