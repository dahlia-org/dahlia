import type { Client } from "../contract/api";
import type { RecordingJob } from "../contract/media";
import { RecordingCaptionFields } from "./RecordingCaptionFields";

type Props = {
  api:Pick<Client,"changeCaptions">;
  job:RecordingJob;
  act:(task:Promise<void>)=>void;
};

export function CaptionControls({api,job,act}:Props) {
  const {recording,captionControl,captionLocale}=job;
  if (job.phase!=="recording") return null;
  function change(locale:string|null, resumeOnly=false) {
    if (captionControl && !captionControl.pending) act(api.changeCaptions({recording,expected:captionControl.revision,locale,resumeOnly}));
  }
  return <div className="caption-controls">
    <RecordingCaptionFields enabled={!!captionLocale} locale={captionLocale ?? job.resumeCaptionLocale ?? "off"} locales={captionControl?.locales}
      pending={captionControl?.pending}
      toggle={captionControl && job.resumeCaptionLocale ? ()=>change(captionLocale ? null : job.resumeCaptionLocale!) : undefined}
      change={value=>change(value==="off" ? null : value, !captionLocale)}/>
  </div>;
}
