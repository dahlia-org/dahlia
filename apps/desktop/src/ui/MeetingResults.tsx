import type { MouseEvent } from "react";
import { AudioLines, CheckSquare, ChevronDown, Ellipsis, Square } from "lucide-react";
import type { SearchHit } from "../contract/library";
import type { RecordingJob } from "../contract/media";
import { language, translate } from "./language";
import { searchFields } from "./search-fields";
import { Highlight } from "./Highlight";
import type { MeetingSection } from "./meetings/sections";
import { clock, date, group, phases } from "./time";

type Props = {
  sections: MeetingSection[];
  fold:(label:string)=>void;
  job?: RecordingJob;
  selection?: string[];
  selected?: string;
  toggle: (hit: SearchHit, event: MouseEvent) => void;
  actions: (id: string) => void;
};

export function MeetingResults({sections,fold,job,selection,selected,toggle,actions}: Props) {
  const shortDate = new Intl.DateTimeFormat(language(), {month: "numeric", day: "numeric"});
  function row(item:SearchHit,index:number,section:string) {
    const label = section || group(item.created,new Date());
    const phase = job?.meeting === item.id ? job.phase : null;
    const {matched, excerpt, matchText} = item;
    const time = !matched && (label === translate("今日") || label === translate("昨日")) ? clock(item.created) : shortDate.format(item.created);
    return <div key={item.id} className="meeting-row" onContextMenu={event => { event.preventDefault(); actions(item.id); }}>
      <button className="row" aria-description={item.title + "　" + date(item.created)} aria-current={!selection && item.id === selected}
        aria-pressed={selection?.includes(item.id)} onClick={event => toggle(item,event)}>
        {selection && (selection.includes(item.id) ? <CheckSquare/> : <Square/>)}
        {phase === "recording" && <AudioLines className="red"/>}
        <span className="meeting-label">
          <span className="truncate"><Highlight text={item.title} match={matched === "title" ? matchText : undefined}/></span>
          {matched && <span className="match-preview">
            <span>{translate(searchFields[matched].label)}</span>
            {matched !== "title" && excerpt && <span className="truncate"><Highlight text={excerpt} match={matchText}/></span>}
          </span>}
        </span>
        <small className={phase === "recording" ? "red" : ""}>{phase ? translate(phases[phase]) : time}</small>
        {!section && !selection && index<9 && <kbd>⌘{index+1}</kbd>}
      </button>
      {!selection && <button className="icon meeting-more" aria-description={translate("会議の操作")} aria-label={translate("「{0}」の操作",item.title)}
        aria-haspopup="dialog" onClick={() => actions(item.id)}><Ellipsis/></button>}
    </div>;
  }
  return sections.map(({label,collapsed,items})=>!label ? items.map((item,index)=>row(item,index,label)) :
    <section className="meeting-section" key={label}>
      <h3><button aria-expanded={!collapsed} disabled={!!selection} onClick={()=>fold(label)}>
        {label}<ChevronDown aria-hidden/>{collapsed && <span>{items.length}</span>}
      </button></h3>
      {!collapsed && items.map((item,index)=>row(item,index,label))}
    </section>);
}
