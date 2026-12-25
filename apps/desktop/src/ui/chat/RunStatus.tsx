import type { AgentTurn } from "../../contract/assistant";
import { ElapsedTime } from "./RequestTime";
import { translate } from "../language";

type Props = {agent?:string; agentTurn?:AgentTurn; started?:number; compacting?:boolean; waiting?:boolean; reviewing?:boolean};

function status({compacting,waiting,reviewing,agentTurn}:Props) {
  if (reviewing) return translate("AI が操作を審査中…");
  if (waiting) return translate("ほかの生成が終わるのを待っています…");
  if (compacting) return translate("コンテキストを圧縮しています…");
  if (agentTurn==="notice") return translate("未対応のイベントを確認中…");
  if (agentTurn==="greeting") return translate("最初のメッセージを準備中…");
}

export function RunStatus(props:Props) {
  const {agent,started}=props;
  const label=status(props);
  if (!label && started===undefined) return null;
  return <div className="chat-running">
    {agent && <bdi>{agent}</bdi>}
    {label && <span role="status">{label}</span>}
    {started!==undefined && <span className="run-time"><ElapsedTime start={started}/></span>}
  </div>;
}
