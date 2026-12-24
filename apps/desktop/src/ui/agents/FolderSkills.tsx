import { useEffect, useState } from "react";
import { BookOpen, ChevronRight, FolderOpen, RefreshCw } from "lucide-react";
import type { Client } from "../../contract/api";
import { latestRequest } from "../workspace-changes";
import { requestError, translate } from "../language";

type Props={api:Client; id:string; name:string; open:()=>void; detail:boolean};

export function FolderSkills({api,id,name,open,detail}:Props) {
  const [catalog,setCatalog]=useState<Awaited<ReturnType<Client["agentSkills"]>>>();
  const [error,fail]=useState("");
  const [version,reload]=useState(0);
  useEffect(()=>{
    const request=latestRequest();
    const load=()=>void request.run(()=>api.agentSkills({id}),result=>{
      setCatalog(result);
      fail("");
    },reason=>{setCatalog(undefined);fail(requestError(reason));});
    load();
    window.addEventListener("focus",load);
    return ()=>{request.cancel();window.removeEventListener("focus",load);};
  },[api,id,name,version]);
  const count=catalog ? catalog.items.length || translate("なし") : error ? "!" : "…";
  if (!detail) return <button type="button" className="quiet" data-detail="skills" onClick={open}>
    <BookOpen aria-hidden/>{translate("エージェント固有のスキル")}<small>{count}</small><ChevronRight aria-hidden/>
  </button>;
  return <>
    <section className="folder-skills">
      <div><FolderOpen aria-hidden/><bdi>{name}</bdi>
        <button type="button" className="quiet" aria-label={translate("一覧を更新")} onClick={()=>reload(value=>value+1)}><RefreshCw aria-hidden/></button>
      </div>
      {catalog && !catalog.items.length && <small>{translate("スキルはありません。")}</small>}
      {catalog?.items.map(item=><div key={item.name}><code>{item.name}</code><small>{item.description}</small></div>)}
      {catalog && <small className="skill-path">~/Dahlia/agents/{catalog.folder}/skills</small>}
      <button type="button" className="quiet" onClick={()=>void api.openAgentSkills({id}).catch(reason=>fail(requestError(reason)))}>
        <FolderOpen aria-hidden/>{translate("Finder で開く")}
      </button>
    </section>
    <small>{translate("各フォルダの SKILL.md をチャットとタスクの指示に追加します。")}</small>
    {!!catalog?.skipped.length && <small role="alert">{translate("読み込めなかった項目：{0}",catalog.skipped.join("、"))}</small>}
    {error && <small role="alert">{error}</small>}
  </>;
}
