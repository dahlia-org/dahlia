import { Fragment } from "react";
import { AudioLines, SquarePen } from "lucide-react";
import type { State } from "../contract/api";
import { clock, date, group, phases } from "./time";

type Props = {
  state?: State;
  select: (id: string) => void;
  create: () => void;
};

export function Sidebar({state, select, create}: Props) {
  const today = new Date();
  return <aside>
    <div className="toolbar electrobun-webkit-app-region-drag"/>
    <button className="new" onClick={create}>
      <SquarePen/>新しいミーティング
    </button>
    <nav aria-label="ミーティング一覧">
      {state?.list.map((item,i,list) => {
        const label = group(item.created, today);
        const phase = state.job?.meeting === item.id ? state.job.phase : null;
        return <Fragment key={item.id}>
          {(!i || group(list[i-1]!.created,today) !== label) && <h3>{label}</h3>}
          <button className="row" title={item.title + "　" + date(item.created)}
            aria-current={item.id === state.meeting?.id} onClick={() => select(item.id)}>
            {phase === "recording" && <AudioLines className="red"/>}
            <span className="truncate">{item.title}</span>
            <small className={phase === "recording" ? "red" : ""}>{phase ? phases[phase] :
              label === "今日" || label === "昨日" ? clock(item.created) :
                new Date(item.created).toLocaleDateString("ja-JP", {month:"numeric",day:"numeric"})}</small>
          </button>
        </Fragment>;
      })}
    </nav>
  </aside>;
}
