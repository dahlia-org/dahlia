import type { AgentTurn } from "../../contract/assistant";
import { translate } from "../language-core";

export type RunState = {agent?:string; agentTurn?:AgentTurn; started?:number; compacting?:boolean; waiting?:boolean; reviewing?:boolean};

export function runStatus({compacting,waiting,reviewing,agentTurn}:RunState) {
  if (reviewing) return translate("AI が操作を審査中…");
  if (waiting) return translate("ほかの生成が終わるのを待っています…");
  if (compacting) return translate("コンテキストを圧縮しています…");
  if (agentTurn==="notice") return translate("未対応のイベントを確認中…");
  if (agentTurn==="greeting") return translate("最初のメッセージを準備中…");
}
