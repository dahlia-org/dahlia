import { createMemo, createSignal, For, Show } from "solid-js";
import { FolderPlus } from "@lucide/solid";
import { type Project, unassigned } from "../../contract/library";
import { projectLabel } from "../language-core";
import { createTranslator } from "../language";
import { ProjectEditor } from "./ProjectEditor";
import { ProjectMark } from "./ProjectMark";

type Props={api:Parameters<typeof ProjectEditor>[0]["api"];projects:Project[];selected?:string;open:(id:string)=>void;pinnedOnly:boolean};

export function ProjectSidebar(props:Props) {
  const t=createTranslator();
  const [creating,create]=createSignal(false);
  const pinned=createMemo(()=>props.projects.filter(project=>project.pinned));
  const others=createMemo(()=>props.pinnedOnly ? [] : props.projects.filter(project=>!project.pinned));
  function row(item:()=>Project) {
    const label=()=>projectLabel(item().id===unassigned ? null : item().name);
    return <button class={item().pinned ? "row pinned-project" : "row"} aria-description={label()}
      aria-current={props.selected===item().id ? "true" : "false"} onClick={()=>props.open(item().id)}>
      <ProjectMark appearance={item().appearance}/><bdi class="truncate">{label()}</bdi>
    </button>;
  }
  return <>
    <Show when={!props.pinnedOnly}>
      <button class="new-project" onClick={()=>create(true)}><FolderPlus/>{t("新規プロジェクト")}</button>
      {row(()=>({id:unassigned,name:"",instructions:""}))}
    </Show>
    <Show when={pinned().length}><div class="list-heading">{t("固定したプロジェクト")}</div></Show>
    <For each={pinned()} keyed={project=>project.id}>{row}</For>
    <Show when={others().length}><div class="list-heading">{t(pinned().length ? "その他のプロジェクト" : "プロジェクト")}</div></Show>
    <For each={others()} keyed={project=>project.id}>{row}</For>
    <Show when={!props.pinnedOnly && !props.projects.length}><p class="notice">{t("プロジェクトはまだありません。")}</p></Show>
    <Show when={creating()}><ProjectEditor api={props.api} close={()=>create(false)} done={id=>{create(false);if (id) props.open(id);}}/></Show>
  </>;
}
