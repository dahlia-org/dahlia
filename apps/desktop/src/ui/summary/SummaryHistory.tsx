import { ChevronDown, History } from "lucide-react";
import type { DocumentPage } from "../../contract/library";
import { translate } from "../language";
import { date } from "../time";

type Props = {page:DocumentPage;revision:string;disabled:boolean;choose:(revision:string)=>void};

export function SummaryHistory({page,revision,disabled,choose}:Props) {
  const entries=page.history.map((item,index)=>{
    const number=page.history.length-index;
    const current=item.id===page.currentVersion;
    const origin=item.origin==="編集" || item.origin==="復元" ? translate(item.origin) : item.origin;
    return {value:current ? "" : item.id, label:current ? translate("第{0}版 · 現在",number) : translate("第{0}版",number),
      details:`${date(item.created)} · ${origin}`};
  });
  const selected=entries.find(entry=>entry.value===revision);
  return <label className="summary-history" aria-description={selected?.details}>
    <History aria-hidden/>{selected?.label}<ChevronDown aria-hidden/>
    <select aria-label={translate("{0}の履歴",translate("要約"))} value={revision} disabled={disabled}
      onChange={event=>choose(event.target.value)}>
      {entries.map(entry=><option value={entry.value} key={entry.value}>{entry.label} · {entry.details}</option>)}
    </select>
  </label>;
}
