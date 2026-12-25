import { CalendarDays, CircleCheck, CircleDashed, CircleHelp, CircleX, Clock3, UserRound } from "lucide-react";
import type { AgendaItem } from "../../contract/calendar";
import { translate } from "../language";

const statuses={
  accepted:[CircleCheck,"参加予定"], tentative:[Clock3,"仮承諾"], declined:[CircleX,"辞退"],
  unconfirmed:[CircleDashed,"未回答"], unknown:[CircleHelp,"回答不明"],
  organizer:[UserRound,"主催"], personal:[CalendarDays,"招待なし"],
} as const;

export function EventStatus({item,mode="icon"}:{item:AgendaItem;mode?:"icon"|"dot"|"detail"}) {
  const {participation,response}=item;
  const status=participation && participation!=="invitee" ? participation : response ?? "unknown";
  const [Icon,message]=statuses[status];
  const label=translate(message);
  const activity=item.away ? "不在" : !item.allDay && item.start<=Date.now() ? "進行中" : undefined;
  return <>
    <span className={mode==="dot" ? "event-dot" : "event-status"} data-response={status}
      role="img" aria-label={label}>
      {mode!=="dot" && <Icon aria-hidden="true"/>}
      {mode==="detail" && label}
    </span>
    {mode==="detail" && activity && <span>{translate(activity)}</span>}
  </>;
}
