import type { MicrophoneRequests } from "../contract/media";
import type { RecordingChoices } from "../contract/recording-preferences";
import type { RequestClient } from "../contract/request";
import { translate } from "./language";
import { MicrophoneOptions, useMicrophones } from "./MicrophoneOptions";
import { MicrophoneVolume } from "./MicrophoneVolume";

type Inputs = Pick<RecordingChoices,"source"|"microphone">;
type Props = {
  api: RequestClient<MicrophoneRequests>;
  settings: Inputs;
  update: (changes:Partial<Inputs>) => void;
};

export function RecordingInputs({api,settings,update}:Props) {
  const {devices,failed,refresh}=useMicrophones(api,settings.source!=="system");
  return <>
    <label data-setting="meetings.source">{translate("録音元")}<select name="source" value={settings.source} onChange={event=>update({source:event.target.value as Inputs["source"]})}>
      <option value="both">{translate("マイクと Mac の音声")}</option>
      <option value="mic">{translate("マイクのみ")}</option><option value="system">{translate("Mac の音声のみ")}</option>
    </select></label>
    {settings.source!=="system" && <>
      <div className="microphone-field" data-setting="meetings.microphone">
        <label>{translate("入力機器")}<select name="microphone" value={settings.microphone} onChange={event=>update({microphone:event.target.value})}>
          <MicrophoneOptions devices={devices} selected={settings.microphone}/>
        </select></label>
        <MicrophoneVolume api={api} devices={devices} selected={settings.microphone} refresh={refresh}/>
      </div>
      {failed && <p role="alert">{translate("入力機器一覧を取得できませんでした。")}</p>}
    </>}
  </>;
}
