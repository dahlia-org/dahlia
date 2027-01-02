import { createMemo, createSignal, For, Show } from "solid-js";
import { ArrowDown, ArrowUp, FolderPlus, Pencil, Pin, PinOff, Search, SquarePen } from "@lucide/solid";
import type { Client } from "../../contract/api";
import { unassigned, type Project } from "../../contract/library";
import { projectLabel, requestError } from "../language-core";
import { createLanguage, createTranslator } from "../language";
import type { ProjectPlace } from "../navigation";
import { date } from "../time";
import { catalogItems } from "./catalog";
import { libraryQuery } from "./library-query";
import { ProjectBrowser } from "./ProjectBrowser";
import { ProjectEditor } from "./ProjectEditor";
import { ProjectMark } from "./ProjectMark";

type Props={
  api:Pick<Client,"project"|"removeProject"|"pinProject"|"projectActivity"|"projectMonth"|"projectMeetings">;
  changes:EventTarget;workspace:string;place:ProjectPlace;items:Project[];
  create:(project:string)=>void;open:(id:string)=>void;projects:(id?:string)=>void;change:(place:ProjectPlace)=>void;
};

export function Projects(props:Props) {
  const t=createTranslator();
  const [editor,edit]=createSignal<{project?:Project}>();
  const project=createMemo(()=>props.items.find(row=>row.id===props.place.id));
  const title=()=>props.place.id===unassigned ? t("未分類") : project() ? projectLabel(project()!.name) : t("プロジェクト");
  return <section class="panel details library workspace-overview projects" aria-label={t("プロジェクト")}>
    <Show when={props.place.id}><button class="quiet project-back" onClick={()=>props.projects()}>{t("すべてのプロジェクト")}</button></Show>
    <header><h2 class="project-heading"><Show when={props.place.id}><ProjectMark appearance={project()?.appearance}/></Show><bdi>{title()}</bdi></h2>
      <Show when={!props.place.id}>
        <button class="primary" onClick={()=>edit({})}><FolderPlus/>{t("新規プロジェクト")}</button>
      </Show>
      <Show when={project()}>{row=><ProjectActions create={props.create} api={props.api} project={row()} expanded edit={()=>edit({project:row()})}/>}</Show>
    </header>
    <Show when={props.place.id} keyed fallback={<>
      <button class="row" onClick={()=>props.projects(unassigned)}><ProjectMark/>{t("未分類")}</button>
      <Catalog {...props} edit={row=>edit({project:row})}/>
    </>}>{id=>
      <Show when={id===unassigned || project()} fallback={<p role="status">{t("削除されたプロジェクトです。")}</p>}>
        <ProjectBrowser {...props} id={id} color={project()?.appearance?.color}/>
      </Show>}
    </Show>
    <Show when={editor()} keyed>{value=>
      <ProjectEditor api={props.api} project={value.project} close={()=>edit(undefined)} done={id=>{
        edit(undefined);
        if (!value.project || (!id && props.place.id)) props.projects(id);
      }}/>}
    </Show>
  </section>;
}

function ProjectActions(props:{api:Props["api"];project:Project;create:Props["create"];expanded?:boolean;edit:()=>void}) {
  const t=createTranslator();
  const [error,fail]=createSignal("");
  const [busy,lock]=createSignal(false);
  async function pin() {
    if (busy()) return;
    const {id,pinned}=props.project;
    lock(true);fail("");
    try {await props.api.pinProject({id,pinned:!pinned});}
    catch (reason) {fail(requestError(reason));}
    finally {lock(false);}
  }
  return <div class="actions project-actions">
    <Show when={error()}><span role="alert">{error()}</span></Show>
    <button class="quiet" aria-label={t(props.project.pinned ? "プロジェクトの固定を解除" : "プロジェクトを固定")}
      aria-pressed={props.project.pinned ? "true" : "false"} disabled={busy()} onClick={pin}>
      {props.project.pinned ? <PinOff/> : <Pin/>}
    </button>
    <button class="quiet" aria-label={t("プロジェクトを編集")} onClick={props.edit}><Pencil/></button>
    <button class={props.expanded ? "primary" : "quiet"} aria-label={t("このプロジェクトに会議を作成")} onClick={()=>props.create(props.project.id)}>
      <SquarePen/><Show when={props.expanded}><span>{t("新しいミーティング")}</span></Show>
    </button>
  </div>;
}

function Catalog(props:Props & {edit:(project:Project)=>void}) {
  const t=createTranslator(),locale=createLanguage();
  const short=createMemo(()=>new Intl.DateTimeFormat(locale(),{dateStyle:"medium"}));
  const activity=libraryQuery(props.changes,()=>props.api.projectActivity({}));
  const items=createMemo(()=>catalogItems(props.items,activity.data() ?? [],props.place,locale()));
  function order(field:"name"|"latest") {
    const selected=()=>(props.place.sort ?? "latest")===field;
    const next=()=>selected() ? !props.place.ascending : field==="name";
    return <button class="quiet" aria-pressed={selected() ? "true" : "false"} aria-description={t(next() ? "昇順" : "降順")}
      onClick={()=>props.change({...props.place,sort:field,ascending:next()})}>
      {t(field==="name" ? "名前" : "最近の会議")}
      <Show when={selected()}>{props.place.ascending ? <ArrowUp/> : <ArrowDown/>}</Show>
    </button>;
  }
  return <div class="project-catalog">
    <div class="catalog-toolbar">
      <label><Search/><input type="search" placeholder={t("プロジェクトを検索")} aria-label={t("プロジェクトを検索")}
        value={props.place.query ?? ""} onInput={event=>props.change({...props.place,query:event.currentTarget.value})}/></label>
      <div role="group" aria-label={t("並べ替え")}>{order("name")}{order("latest")}</div>
    </div>
    <Show when={activity.error()}><p role="alert">{activity.error()} <button onClick={activity.refresh}>{t("再試行")}</button></p></Show>
    <For each={items()} keyed={row=>row.project.id}
      fallback={<p class="notice" role="status">{t(props.items.length ? "一致するプロジェクトはありません。" : "プロジェクトはまだありません。")}</p>}>
      {row=><div class="catalog-item" role="group" aria-label={projectLabel(row().project.name)}>
        <button class="row" onClick={()=>props.projects(row().project.id)}>
          <ProjectMark appearance={row().project.appearance}/><bdi class="truncate">{projectLabel(row().project.name)}</bdi>
          <Show when={row().project.pinned}><Pin class="pin-mark" aria-label={t("固定済み")}/></Show>
          <Show when={activity.data()}>
            <small>{t("会議 {0} 件",row().activity?.count ?? 0)}</small>
            <time aria-description={row().activity && date(row().activity!.latest)}>{row().activity ? short().format(row().activity!.latest) : "—"}</time>
          </Show>
        </button>
        <ProjectActions create={props.create} api={props.api} project={row().project} edit={()=>props.edit(row().project)}/>
      </div>}
    </For>
  </div>;
}
