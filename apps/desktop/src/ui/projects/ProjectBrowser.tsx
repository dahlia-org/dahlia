import { CalendarDays, ChevronLeft, ChevronRight, List, X } from "lucide-react";
import { useEffect, useRef, type ReactNode } from "react";
import type { Client } from "../../contract/api";
import { unassigned, type Project } from "../../contract/library";
import { clickedBackdrop } from "../dialog-backdrop";
import { language, translate } from "../language";
import type { ProjectPlace } from "../navigation";
import { rememberProjectMode } from "./display-mode";
import { monthStart } from "./month";
import { ProjectCalendar } from "./ProjectCalendar";
import { ProjectMeetingList } from "./ProjectMeetingList";
import { ProjectQuery } from "./ProjectQuery";

type Props = {
  api: Pick<Client, "projectMeetings" | "projectMonth">;
  revision: number;
  workspace: string;
  project: Project;
  place: ProjectPlace;
  change: (view: ProjectPlace) => void;
  select: (id: string) => void;
};

function DayDialog({day, close, children}: {day: number; close: () => void; children: ReactNode}) {
  const dialog = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    const element = dialog.current!;
    element.showModal();
    return () => element.close();
  }, []);
  const label = new Date(day).toLocaleDateString(language(), {dateStyle: "full"});
  return <dialog ref={dialog} className="project-day" aria-label={label}
    onCancel={event => { event.preventDefault(); close(); }} onClick={event => { if (clickedBackdrop(event)) close(); }}>
    <div className="day-heading"><h3>{label}</h3><button autoFocus className="quiet" aria-label={translate("閉じる")} onClick={close}><X/></button></div>
    {children}
  </dialog>;
}

function MonthPicker({month, setMonth}: {month: number; setMonth: (month: number) => void}) {
  const current = monthStart(Date.now());
  return <div className="month-picker">
    <strong aria-live="polite">{new Date(month).toLocaleDateString(language(), {year: "numeric", month: "long"})}</strong>
    <button className="quiet" aria-label={translate("前の月")} onClick={() => setMonth(monthStart(month, -1))}><ChevronLeft/></button>
    <button className="quiet" disabled={month === current} onClick={() => setMonth(current)}>{translate("今月")}</button>
    <button className="quiet" aria-label={translate("次の月")} onClick={() => setMonth(monthStart(month, 1))}><ChevronRight/></button>
  </div>;
}

export function ProjectBrowser({api, project, workspace, revision, place, change, select}: Props) {
  const {month, day, offset = 0} = place;
  const calendar = month !== undefined;
  const setMonth = (month?: number) => change({...place, month, day: undefined, offset: 0});
  function mode(next: boolean) {
    if (calendar === next) return;
    rememberProjectMode(workspace, next);
    setMonth(next ? monthStart(Date.now()) : undefined);
  }
  const list = <ProjectMeetingList api={api} revision={revision} id={project.id} day={day} offset={offset}
    select={select} page={offset => change({...place, offset})}/>;
  return <div className="project-browser" data-color={project.appearance?.color}>
    <div className="project-toolbar">
      {calendar ? <MonthPicker month={month} setMonth={setMonth}/> : <h3>{translate(project.id === unassigned ? "ミーティング一覧" : "プロジェクトの会議")}</h3>}
      <div className="project-mode" role="group" aria-label={translate("会議の表示方法")}>
        <button aria-pressed={!calendar} onClick={() => mode(false)}><List/>{translate("一覧")}</button>
        <button aria-pressed={calendar} onClick={() => mode(true)}><CalendarDays/>{translate("月表示")}</button>
      </div>
    </div>
    {calendar ? <ProjectQuery key={month} revision={revision} load={() => api.projectMonth({id: project.id, month})}>
      {days => <ProjectCalendar month={month} days={days} select={select} openDay={day => change({...place, day, offset: 0})}/>}
    </ProjectQuery> : list}
    {calendar && day !== undefined && <DayDialog day={day} close={() => setMonth(month)}>{list}</DayDialog>}
  </div>;
}
