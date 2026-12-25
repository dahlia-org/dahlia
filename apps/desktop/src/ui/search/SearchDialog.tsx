import {useLayoutEffect,useRef,type KeyboardEventHandler,type ReactNode} from "react";
import {X} from "lucide-react";
import type {Client,State} from "../../contract/api";
import {projectLabel, translate} from "../language";
import {ProjectQuery} from "../projects/ProjectQuery";
import {ProjectMark} from "../projects/ProjectMark";
import "./dialog.css";

type Props={close:()=>void; onKeyDown:KeyboardEventHandler<HTMLElement>; children:ReactNode};

export function SearchDialog({close,onKeyDown,children}:Props) {
  const ref=useRef<HTMLDialogElement>(null);
  useLayoutEffect(()=>{
    const dialog=ref.current!;
    dialog.showModal();
    dialog.querySelector<HTMLInputElement>("#search")?.select();
    return ()=>dialog.close();
  },[]);
  return <dialog className="search-dialog" ref={ref} aria-label={translate("全文検索")}
    onCancel={event=>{if(event.target===event.currentTarget){event.preventDefault();close();}}}
    onKeyDown={event=>{
      onKeyDown(event);
      if (event.defaultPrevented || event.nativeEvent.isComposing || event.keyCode===229 || event.key!=="Escape") return;
      if (event.target===ref.current?.querySelector("#search")) {event.preventDefault();close();}
    }}
    onClick={event=>{if(event.target===event.currentTarget) close();}}>
    <div className="search-panel">
      {children}
      <button className="icon search-close" aria-label={translate("閉じる")} onClick={close}><X/></button>
    </div>
  </dialog>;
}

export function RecentProjects({api,state,open}:{api:Client;state:State;open:(id:string)=>void}) {
  if (!state.projects.length) return null;
  return <ProjectQuery revision={state.libraryRevision} load={()=>api.projectActivity({})}>{activity=>{
    const projects=new Map(state.projects.map(project=>[project.id,project]));
    const recent=activity.filter(item=>item.count && projects.has(item.id)).sort((left,right)=>right.latest-left.latest).slice(0,4);
    if (!recent.length) return null;
    return <>
      <h3 className="list-heading">{translate("最近のプロジェクト")}</h3>
      {recent.map(({id,count})=>{
        const project=projects.get(id)!;
        return <button key={id} className="row" onClick={()=>open(id)}>
          <ProjectMark appearance={project.appearance}/><bdi className="truncate">{projectLabel(project.name)}</bdi>
          <small>{translate("会議 {0} 件",count)}</small>
        </button>;
      })}
    </>;
  }}</ProjectQuery>;
}
