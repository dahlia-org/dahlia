import { Mic, Monitor } from "lucide-react";
import type { Client } from "../contract/api";
import type { AudioInput, RecordingJob } from "../contract/media";
import { translate } from "./language";
import { useRecordingPreview } from "./useRecordingPreview";

function InputMeter({source,level,only}: {source:AudioInput; level?:number; only:boolean}) {
  const mic = source === "mic";
  const label = translate(mic ? "マイクの入力レベル" : "Mac の音声レベル");
  const name = only ? translate(mic ? "マイクのみ" : "Mac の音声のみ") : mic ? translate("マイク") : "Mac";
  return <span className="input-meter" aria-description={label}>
    {mic ? <Mic/> : <Monitor/>}{name}
    <span role="meter" aria-label={label} aria-valuemin={0} aria-valuemax={100} aria-valuenow={level ?? 0}
      aria-valuetext={level===undefined ? translate("入力を待っています") : undefined} data-source={source}>
      <span style={{transform:`scaleX(${(level ?? 0)/100})`}}/>
    </span>
  </span>;
}

export function InputLevels({api,recording,source}: {
  api:Pick<Client,"inputLevels">; recording:string; source:RecordingJob["source"];
}) {
  const levels = useRecordingPreview(api.inputLevels,recording,100);
  if (!source) return <span>{translate("入力停止")}</span>;
  return <div className="input-levels">
    {source!=="system" && <InputMeter source="mic" level={levels?.mic} only={source==="mic"}/>}
    {source!=="mic" && <InputMeter source="system" level={levels?.system} only={source==="system"}/>}
  </div>;
}
