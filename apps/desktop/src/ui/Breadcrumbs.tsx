import { FileText, LayoutGrid } from "lucide-react";
import { useEffect, useId, useLayoutEffect, useRef, useState, type ReactNode } from "react";
import type { Client, State } from "../contract/api";
import { unassigned } from "../contract/library";
import { projectLabel, translate } from "./language";
import { ProjectMark } from "./projects/ProjectMark";
import { ProjectMeetingList } from "./projects/ProjectMeetingList";

type Props = {
  api: Pick<Client, "projectMeetings">;
  state: Pick<State, "projects" | "libraryRevision">;
  projectId?: string | null;
  meeting?: {id: string; title: string} | null;
  projects: (id?: string) => void;
  select: (id: string) => void;
};

function Crumb({icon, label, heading, children, wide}: {
  icon: ReactNode; label: string; heading: string; children: ReactNode; wide?: boolean;
}) {
  const id = useId();
  const trigger = useRef<HTMLButtonElement>(null);
  const panel = useRef<HTMLDivElement>(null);
  const [open, setOpen] = useState(false);
  const hovering = useRef(false);
  const timer = useRef<ReturnType<typeof setTimeout>>(undefined);
  const cancel = () => clearTimeout(timer.current);
  useEffect(() => cancel, []);
  useLayoutEffect(() => {
    if (!open) return;
    const dismiss = () => panel.current?.hidePopover();
    window.addEventListener("resize", dismiss);
    return () => window.removeEventListener("resize", dismiss);
  }, [open]);
  function leave() {
    cancel();
    if (hovering.current) timer.current = setTimeout(() => panel.current?.hidePopover(), 180);
  }
  return <>
    <button ref={trigger} popoverTarget={id} aria-expanded={open} className="electrobun-webkit-app-region-no-drag" onPointerEnter={event => {
      cancel();
      if (!open && event.pointerType === "mouse") timer.current = setTimeout(() => {
        hovering.current = true;
        panel.current?.showPopover();
      }, 300);
    }} onPointerLeave={leave} onClick={event => {
      cancel();
      if (hovering.current) event.preventDefault();
      hovering.current = false;
    }}>
      {icon}<bdi className="truncate">{label}</bdi>
    </button>
    <div id={id} ref={panel} popover="auto" role="group" aria-label={heading} data-wide={wide}
      className="crumb-menu electrobun-webkit-app-region-no-drag rounded-xl border border-input bg-background text-foreground shadow-lg"
      onToggle={event => {
        setOpen(event.newState === "open");
        if (event.newState === "closed") { hovering.current = false; return; }
        const rect = trigger.current!.getBoundingClientRect();
        const menu = event.currentTarget;
        menu.style.top = `${rect.bottom + 5}px`;
        menu.style.left = `${Math.max(10, Math.min(rect.left, innerWidth - menu.offsetWidth - 10))}px`;
      }}
      onPointerEnter={cancel} onPointerLeave={leave}
      onClick={event => { if ((event.target as Element).closest("button.row")) event.currentTarget.hidePopover(); }}>
      {open && <><h3>{heading}</h3>{children}</>}
    </div>
  </>;
}

function MeetingOptions({api, state, id, select}: Pick<Props, "api" | "state" | "select"> & {id: string}) {
  const [offset, page] = useState(0);
  return <ProjectMeetingList api={api} revision={state.libraryRevision} id={id} offset={offset} page={page} select={select}/>;
}

export function Breadcrumbs({api, state, projectId, meeting, projects, select}: Props) {
  const project = state.projects.find(item => item.id === projectId);
  const id = project?.id ?? unassigned;
  const workspace = translate("ワークスペース");
  const showProjects = project || (!meeting && !projectId && state.projects.length > 0);
  const options = state.projects.map(item => <button key={item.id} className="row" onClick={() => projects(item.id)}>
    <ProjectMark appearance={item.appearance}/><bdi className="truncate">{projectLabel(item.name)}</bdi>
  </button>);
  const openMeeting = (next: string) => { if (next !== meeting?.id) select(next); };
  return <nav className="breadcrumbs" aria-label={translate("パンくず")}>
    <Crumb wide icon={<LayoutGrid/>} label={workspace} heading={workspace}>
      {!showProjects && options}
      <h3>{translate("ミーティング")}</h3>
      <MeetingOptions api={api} state={state} id={unassigned} select={openMeeting}/>
    </Crumb>
    {showProjects && <>
      <span aria-hidden>/</span>
      <Crumb icon={<ProjectMark appearance={project?.appearance}/>} heading={translate("プロジェクト")}
        label={project ? projectLabel(project.name) : translate("プロジェクト")}>
        {options}
      </Crumb>
    </>}
    {meeting && <>
      <span aria-hidden>/</span>
      <Crumb wide icon={<FileText/>} label={meeting.title.trim() || translate("新しいミーティング")} heading={translate("ミーティング")}>
        <MeetingOptions key={id} api={api} state={state} id={id} select={openMeeting}/>
      </Crumb>
    </>}
  </nav>;
}
