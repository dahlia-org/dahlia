import { useState } from "react";
import { Square } from "lucide-react";
import type { AgentTurn } from "../../contract/assistant";
import { ElapsedTime } from "./RequestTime";
import { translate } from "../language";

type Props = {agent?:string; agentTurn?:AgentTurn; started?:number; compacting?:boolean; waiting?:boolean; reviewing?:boolean; stop:()=>Promise<void>};

function status({compacting,waiting,reviewing,agentTurn}:Props) {
  if (reviewing) return translate("AI が操作を審査中…");
  if (waiting) return translate("ほかの生成が終わるのを待っています…");
  if (compacting) return translate("コンテキストを圧縮しています…");
  if (agentTurn==="notice") return translate("未対応のイベントを確認中…");
  if (agentTurn==="greeting") return translate("最初のメッセージを準備中…");
  return translate("生成中…");
}

export function RunStatus(props:Props) {
  const {agent,started,stop}=props;
  const [stopping,setStopping]=useState(false);
  async function interrupt() {
    setStopping(true);
    try { await stop(); }
    finally { setStopping(false); }
  }
  return <div className="chat-running">
    {agent && <bdi>{agent}</bdi>}
    <span role="status">{status(props)}</span>
    {started!==undefined && <span className="run-time"><ElapsedTime start={started}/></span>}
    <button disabled={stopping} onClick={interrupt}><Square/>{translate("中止")}</button>
  </div>;
}
