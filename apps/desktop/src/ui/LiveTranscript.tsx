import { translate } from "./language";
import { Mic, Monitor } from "lucide-react";
import type { Client } from "../contract/api";
import type { RecordingJob } from "../contract/media";

import { useRecordingPreview } from "./useRecordingPreview";

export function Captions({api, recording, source}: {
  api: Pick<Client, "captions">; recording: string; source: RecordingJob["live"];
}) {
  const preview = useRecordingPreview(api.captions, recording, 300) ?? {};
  return <section aria-label={translate("ライブ字幕")} className="details live-captions">
    <b>{translate("ライブ字幕（未確定）")}</b>
    {source !== "system" && <p data-waiting={!preview.mic}><Mic/> {preview.mic || translate("マイクの発話を待っています")}</p>}
    {source !== "mic" && <p data-waiting={!preview.system}><Monitor/> {preview.system || translate("Mac の音声を待っています")}</p>}
    {preview.translationUnavailable && <small role="status">{translate("翻訳を利用できません。Mac の翻訳言語を確認してください。")}</small>}
  </section>;
}
