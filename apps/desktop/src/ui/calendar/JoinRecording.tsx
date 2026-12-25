import { Video } from "lucide-react";
import { useState } from "react";
import type { CalendarRequests, Occurrence } from "../../contract/calendar";
import type { RequestClient } from "../../contract/request";
import { translate } from "../language";
import { useAgenda } from "./AgendaProvider";

type Props = {
  api: RequestClient<CalendarRequests>;
  occurrence: Occurrence;
  host: string;
  id?: string;
  disabled?: boolean;
  opened?: (meeting: string) => void;
  run: (action: () => Promise<void>) => void;
};

export function JoinRecording({api, occurrence, host, id, disabled, run, opened}: Props) {
  const {plan, reload} = useAgenda();
  const [joining, setJoining] = useState(false);
  if (!plan) return null;
  const {event, start} = occurrence;
  const capture = plan.capture === "window" ? translate("会議ウィンドウのみ自動撮影") :
    plan.capture === "display" ? translate("主画面全体を自動撮影") : translate("自動撮影なし");
  const audioOnly = plan.capture === "off" && !plan.liveCanvas && !plan.analyzeCaptures;
  return <button className="join" type="button" aria-description={host} disabled={disabled || joining} onClick={()=>run(async()=>{
    setJoining(true);
    try {
      const meeting = await api.joinAndRecord({event, start, host, id, plan});
      reload();
      opened?.(meeting);
    } finally { setJoining(false); }
  })}>
    <Video/>
    <bdi>
      {joining ? translate("参加しています…") : translate(audioOnly ? "会議に参加（録音のみ）" : "会議に参加・録音")}
      {!audioOnly && <small>
        {capture} · {plan.liveCanvas ? translate("発話と撮影画像をライブ Canvas に送信") : translate("ライブ Canvas への送信なし")}
        {plan.analyzeCaptures && <> · {translate("撮影画像を AI に送信")}</>}
      </small>}
    </bdi>
  </button>;
}
