import type { DisplayLanguage } from "../contract/appearance";
import { attends, type CalendarEvent, type CalendarRule, type SignalOccurrence } from "../contract/calendar-signals";

const day = 86400000;
const pad = (value:number) => String(value).padStart(2,"0");
type Agenda = {kind:"dailyAgenda"|"weeklyAgenda"; key:string; until:number};

function isoWeek(local:Date) {
  const thursday = new Date(Date.UTC(local.getFullYear(),local.getMonth(),local.getDate()));
  thursday.setUTCDate(thursday.getUTCDate() + 4 - (thursday.getUTCDay() || 7));
  const year = thursday.getUTCFullYear();
  const week = 1 + Math.floor((thursday.getTime() - Date.UTC(year,0,1)) / (7 * day));
  return `${year}-W${pad(week)}`;
}

export function dueAgendas(rule:CalendarRule,now:number) {
  const local = new Date(now);
  const time = `${pad(local.getHours())}:${pad(local.getMinutes())}`;
  const agendas:Agenda[] = [];
  if (rule.dailyAt && rule.dailyAt <= time) {
    const date = `${local.getFullYear()}-${pad(local.getMonth()+1)}-${pad(local.getDate())}`;
    const until = new Date(local.getFullYear(),local.getMonth(),local.getDate()+1).getTime();
    agendas.push({kind:"dailyAgenda",key:`daily:${date}`,until});
  }
  if (rule.weeklyAt && rule.weeklyAt <= time && rule.weekday === local.getDay()+1) {
    agendas.push({kind:"weeklyAgenda",key:`weekly:${isoWeek(local)}`,until:now+7*day});
  }
  return agendas;
}

function description(item:SignalOccurrence,weekly:boolean,japanese:boolean) {
  const start = new Date(item.start);
  const date = weekly ? `${start.getMonth()+1}/${start.getDate()} ` : "";
  const time = item.allDay ? (japanese ? "終日" : "All day") : `${pad(start.getHours())}:${pad(start.getMinutes())}`;
  const title = item.title.slice(0,1024).replace(/\s+/g," ").trim();
  return `${date}${time} ${title}`;
}

export function meetingNote(entry:SignalOccurrence,language:DisplayLanguage,eventAt?:CalendarEvent) {
  if (eventAt) return Array.from(description(entry,true,language==="ja")).slice(0,500).join("");
  const japanese = language === "ja";
  const header = japanese ? "会議前にカレンダーで詳細を確認してください。" : "Check the calendar for details before the meeting.";
  return Array.from(`${header}\n${description(entry,true,japanese)}`).slice(0,500).join("");
}

export function agendaNote(agenda:Agenda,rule:CalendarRule,entries:SignalOccurrence[],now:number,partial:boolean,language:DisplayLanguage) {
  const items = entries.filter(item=>item.start<agenda.until && item.end>now && attends(item,rule))
    .sort((left,right)=>left.start-right.start || left.end-right.end);
  const weekly = agenda.kind === "weeklyAgenda";
  const japanese = language === "ja";
  const header = japanese ? `${weekly ? "今後7日間" : "今日残り"}の予定（${items.length}件）`
    : `${weekly ? "Next 7 days" : "Rest of today"} (${items.length} events)`;
  const lines = [header];
  if (partial) lines.push(japanese ? "一覧と件数は取得できたカレンダーの分だけです。" : "Only available calendars are listed and counted.");
  if (rule.acceptedOnly) lines.push(japanese ? "承諾した予定だけ（主催・出席者なしを含む）" : "Accepted events only, including hosted and solo events.");
  const footer = japanese ? "詳細はカレンダーで確認してください。" : "Check the calendar for details.";
  const render = (count:number) => {
    const more = count ? [japanese ? `ほか ${count} 件` : `${count} more`] : [];
    return [...lines,...more,footer].join("\n");
  };
  for (const [index,item] of items.entries()) {
    lines.push(description(item,weekly,japanese));
    const remaining = items.length-index-1;
    if (Array.from(render(remaining)).length>500) {
      lines.pop();
      return render(remaining+1);
    }
  }
  return render(0);
}
