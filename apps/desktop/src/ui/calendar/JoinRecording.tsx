import { Circle } from "lucide-react";
import { useId, useState } from "react";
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
  run: (action: () => Promise<void>) => void;
  opened?: (meeting: string) => void;
};

export function JoinRecording({api, occurrence, host, id, disabled, run, opened}: Props) {
  const {plan, blocked, reload} = useAgenda();
  const [joining, setJoining] = useState(false);
  const description = useId();
  if (!plan) return null;
  const {event, start} = occurrence;
  const capture = plan.capture === "window" ? translate("会議ウィンドウのみ自動撮影") :
    plan.capture === "display" ? translate("主画面全体を自動撮影") : translate("自動撮影なし");
  return <div className="join-recording">
    <small id={description}>{blocked ? translate("録音・文字起こし・再生が終わると利用できます。") : <>
      {capture}<br/>{plan.liveCanvas ? translate("発話と撮影画像をライブ Canvas に送信") : translate("ライブ Canvas への送信なし")}
      {plan.analyzeCaptures && <><br/>{translate("撮影画像を AI に送信")}</>}
    </>}</small>
    <button type="button" aria-describedby={description} disabled={disabled || blocked || joining} onClick={()=>run(async()=>{
      setJoining(true);
      try {
        const meeting = await api.joinAndRecord({event, start, host, id, plan});
        reload();
        opened?.(meeting);
      } finally { setJoining(false); }
    })}><Circle fill="currentColor"/>{translate(joining ? "参加しています…" : "参加して録音")}</button>
  </div>;
}
