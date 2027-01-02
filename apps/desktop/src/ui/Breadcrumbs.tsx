import { createEffect, createMemo, createSignal, For, onCleanup, Show } from "solid-js";
import type { JSX } from "@solidjs/web";
import { ChevronRight, FileText, LayoutGrid } from "@lucide/solid";
import type { Client } from "../contract/api";
import { unassigned, type Meeting, type Project } from "../contract/library";
import type { ProjectPlace } from "./navigation";
import { projectLabel } from "./language-core";
import { createTranslator } from "./language";
import { libraryQuery } from "./projects/library-query";
import { MeetingPage } from "./projects/ProjectBrowser";
import { ProjectMark } from "./projects/ProjectMark";

type Props={
  api:Pick<Client,"projectActivity"|"projectMeetings">;changes:EventTarget;items:Project[];
  projectId?:string|null;meeting?:Meeting|null;
  workspace:()=>void;projects:(id:string)=>void;open:(id:string)=>void;
};

function Crumb(props:{icon:JSX.Element;label:string;title:string;nested?:boolean;current?:boolean;navigate?:()=>void;children:JSX.Element}) {
  const id=crypto.randomUUID();
  const [expanded,expand]=createSignal(false);
  let trigger!:HTMLButtonElement,popup!:HTMLDivElement,timer:ReturnType<typeof setTimeout>;
  const cancel=()=>clearTimeout(timer);
  function hide() {cancel();popup.hidePopover();}
  function open() {
    cancel();
    if (!trigger.isConnected || popup.matches(":popover-open")) return;
    const rect=trigger.getBoundingClientRect();
    popup.showPopover();
    const left=props.nested ? rect.right+popup.offsetWidth+8<=innerWidth ? rect.right+4 : rect.left-popup.offsetWidth-4 : rect.left;
    const top=Math.max(8,props.nested ? rect.top-6 : rect.bottom+4);
    popup.style.left=Math.max(8,Math.min(left,innerWidth-popup.offsetWidth-8))+"px";
    popup.style.top=top+"px";
    if (props.nested) popup.style.translate="0 min(0px, calc("+(innerHeight-top-8)+"px - 100%))";
    else popup.style.maxHeight=Math.max(80,Math.min(420,innerHeight-top-8))+"px";
    expand(true);
  }
  onCleanup(cancel);
  createEffect(expanded,active=>{
    if (!active) return;
    window.addEventListener("resize",hide);
    return ()=>window.removeEventListener("resize",hide);
  });
  function key(event:KeyboardEvent) {
    if (event.defaultPrevented || event.isComposing || event.altKey || event.ctrlKey || event.metaKey) return;
    const key=event.key;
    if (expanded() && (key==="Escape" || props.nested && key==="ArrowLeft")) {
      event.preventDefault();event.stopPropagation();hide();trigger.focus();return;
    }
    if (props.nested && !expanded() && key!=="ArrowRight") return;
    if (!(props.nested && key==="ArrowRight") && !["ArrowDown","ArrowUp","Home","End"].includes(key)) return;
    if (!expanded() && !key.startsWith("Arrow")) return;
    event.preventDefault();
    open();
    requestAnimationFrame(()=>{
      if (!popup.matches(":popover-open")) return;
      const rows=Array.from(popup.querySelectorAll<HTMLButtonElement>("button:enabled")).filter(row=>row.closest("[popover]")===popup);
      const index=rows.indexOf(event.target as HTMLButtonElement);
      const last=rows.length-1;
      const next=key==="Home" ? 0 : key==="End" ? last : key==="ArrowUp" ? index<=0 ? last : index-1 : index===last ? 0 : index+1;
      rows[next]?.focus();
    });
  }
  return <div class="crumb" onKeyDown={key} onPointerEnter={cancel} onPointerLeave={()=>{
    cancel();timer=setTimeout(()=>{if (!popup.contains(document.activeElement)) hide();},180);
  }} onFocusOut={event=>{if (event.relatedTarget instanceof Node && !event.currentTarget.contains(event.relatedTarget)) hide();}}>
    <button ref={trigger} class={(props.nested ? "row":"path")+" electrobun-webkit-app-region-no-drag"}
      aria-description={props.title} aria-expanded={expanded() ? "true":"false"} aria-controls={id}
      aria-current={props.current ? "true":undefined} popovertarget={id}
      onPointerEnter={event=>{cancel();if (event.pointerType==="mouse" && !expanded()) timer=setTimeout(open,250);}}
      onClick={event=>{
        event.preventDefault();
        if (props.navigate) {hide();props.navigate();}
        else if (expanded()) hide();
        else open();
      }}>
      {props.icon}<bdi class="truncate">{props.label}</bdi>{props.nested && <ChevronRight/>}
    </button>
    <div ref={popup} id={id} popover="auto" role="group" aria-label={props.title}
      class="crumb-menu rounded-xl border border-input bg-background text-foreground shadow-lg electrobun-webkit-app-region-no-drag"
      onClick={event=>{if ((event.target as Element).closest("button.row")) hide();}}
      onToggle={event=>{if (event.target===popup) expand(event.newState==="open");}}>
      <Show when={expanded()}>{props.children}</Show>
    </div>
  </div>;
}

function Meetings(props:Props & {id:string}) {
  const [place,change]=createSignal<ProjectPlace>({page:"projects"});
  return <Show when={place()} keyed>{page=>
    <MeetingPage menu id={props.id} api={props.api} changes={props.changes} current={props.meeting?.id}
      place={page} change={change}
      open={id=>{if (id!==props.meeting?.id) props.open(id);}}/>}
  </Show>;
}

function ProjectRows(props:Props) {
  const t=createTranslator();
  const activity=libraryQuery(props.changes,()=>props.api.projectActivity({}));
  const populated=createMemo(()=>new Set(activity.data()?.filter(item=>item.count>0).map(item=>item.id)));
  return <>
    {activity.error() && <p role="alert">{activity.error()} <button onClick={activity.refresh}>{t("再試行")}</button></p>}
    <For each={props.items} keyed={item=>item.id}>{item=>{
      const open=()=>props.projects(item().id);
      const current=()=>item().id===props.projectId;
      return <Show when={populated().has(item().id)} fallback={
        <button class="row" aria-current={current() ? "true":"false"} onClick={open}>
          <ProjectMark appearance={item().appearance}/><bdi class="truncate">{projectLabel(item().name)}</bdi>
        </button>}>
        <Crumb nested current={current()} navigate={open} icon={<ProjectMark appearance={item().appearance}/>}
          label={projectLabel(item().name)} title={t("ミーティング")}>
          <h3>{t("ミーティング")}</h3><Meetings {...props} id={item().id}/>
        </Crumb>
      </Show>;
    }}</For>
  </>;
}

function Contents(props:Props) {
  const t=createTranslator();
  return <>
    <h3>{t(props.items.length ? "プロジェクト":"ミーティング")}</h3>
    {!!props.items.length && <ProjectRows {...props}/>}
    <Meetings {...props} id={unassigned}/>
  </>;
}

function WorkspaceEntry(props:Props) {
  const t=createTranslator();
  const workspace=()=>t("ワークスペース");
  const submenu=()=><Crumb nested icon={<LayoutGrid/>} label={workspace()} title={workspace()} navigate={props.workspace}>
    <Contents {...props}/>
  </Crumb>;
  return <Show when={!props.items.length} fallback={submenu()}>{_empty=>{
    const page=libraryQuery(props.changes,()=>props.api.projectMeetings({id:unassigned,offset:0}));
    return <>
      {page.error() && <p role="alert">{page.error()} <button onClick={page.refresh}>{t("再試行")}</button></p>}
      <Show when={page.data()?.items.length} fallback={<button class="row" onClick={props.workspace}><LayoutGrid/>{workspace()}</button>}>
        {submenu()}
      </Show>
    </>;
  }}</Show>;
}

export function Breadcrumbs(props:Props) {
  const t=createTranslator();
  const project=createMemo(()=>props.items.find(item=>item.id===props.projectId));
  const workspace=()=>t("ワークスペース");
  return <nav class="breadcrumbs" aria-label={t("パンくず")}>
    <Crumb icon={<LayoutGrid/>} label={workspace()} title={workspace()} navigate={props.workspace}>
      <h3>{workspace()}</h3>
      <WorkspaceEntry {...props}/>
    </Crumb>
    <Show when={project()}>{item=><>
      <span aria-hidden="true">/</span>
      <Crumb icon={<ProjectMark appearance={item().appearance}/>} label={projectLabel(item().name)}
        title={t("プロジェクト")} navigate={()=>props.projects(item().id)}>
        <Contents {...props}/>
      </Crumb>
    </>}</Show>
    <Show when={props.meeting}>{meeting=><>
      <span aria-hidden="true">/</span>
      <Crumb icon={<FileText/>} label={meeting().title.trim() || t("新しいミーティング")} title={t("ミーティング")}>
        <Show when={project()?.id} keyed fallback={<Contents {...props}/>}>{id=><>
          <h3>{t("ミーティング")}</h3><Meetings {...props} id={id}/>
        </>}</Show>
      </Crumb>
    </>}</Show>
  </nav>;
}
