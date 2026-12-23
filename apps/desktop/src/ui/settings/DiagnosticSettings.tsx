import { AudioLines, Logs } from "lucide-react";
import { useState } from "react";
import type { DiagnosticRequests } from "../../contract/diagnostics";
import type { RequestClient } from "../../contract/request";
import { translate } from "../language";
import { DiagnosticLog } from "./DiagnosticLog";
import { AudioUsageView } from "./AudioUsageView";
import "./diagnostics.css";

export function DiagnosticSettings({api}: {api: RequestClient<DiagnosticRequests>}) {
  const [audio, selectAudio] = useState(false);
  return <div className="diagnostic-center">
    <h2>{translate("診断")}</h2>
    <div className="diagnostic-mode" role="group" aria-label={translate("診断")}>
      <button type="button" aria-pressed={!audio} onClick={() => selectAudio(false)}><Logs/>{translate("アプリログ")}</button>
      <button type="button" aria-pressed={audio} onClick={() => selectAudio(true)}><AudioLines/>{translate("音声の使用状況")}</button>
    </div>
    {audio ? <AudioUsageView api={api}/> : <DiagnosticLog api={api}/>}
  </div>;
}
