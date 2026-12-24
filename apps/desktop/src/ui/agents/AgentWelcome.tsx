import { ArrowUpLeft, CalendarClock, ListChecks, Sparkles, Workflow } from "lucide-react";
import type { Agent } from "../../contract/assistant";
import { chatToolPolicy, allowsAgentTool } from "../../contract/agent-tools";
import { translate } from "../language";
import { AgentAvatar } from "./AgentAvatar";

function starters(agent:Agent) {
  const policy = chatToolPolicy(agent);
  const tracking = agent.skills.includes("action-items") && agent.skills.includes("meeting-search");
  const examples = [{Icon:Sparkles, text:agent.soul.trim() ? translate("何を任せられますか？ まず一つ例を見せてください。") : translate("私に合う役割を一緒に決めてください。") }];
  if (tracking && allowsAgentTool(policy,"review_list")) examples.push({Icon:ListChecks,text:translate("継続リストから今日が期限の宿題を教えてください。")});
  else if (!agent.paused && allowsAgentTool(policy,"thread_list")) examples.push({Icon:Workflow,text:translate("進行中のタスクと、私の判断を待っているものを教えてください。")});
  if (allowsAgentTool(policy,"schedule")) examples.push({Icon:CalendarClock,text:tracking ? translate("平日9時に会議の要約から継続リストを更新してください。") : translate("平日9時に仕事を始めるためのチェック項目を届けてください。")});
  return examples;
}

type Props = {agent:Agent; canSuggest:boolean; suggest:(value:string)=>void};

export function AgentWelcome({agent,canSuggest,suggest}:Props) {
  const role = agent.soul.split("\n").map(line=>line.trim()).find(line=>line && !line.startsWith("#"));
  return <div className="empty agent-welcome">
    <AgentAvatar profile={agent}/>
    <b>{translate("こんにちは、{0} です。",agent.name)}</b>
    <p>{role?.slice(0,240) || translate("まず、どんな仕事を手伝いましょうか？")}</p>
    {canSuggest && <div className="starter-list">{starters(agent).map(({Icon,text})=><button key={text} onClick={()=>suggest(text)}>
      <Icon/><span>{text}</span><ArrowUpLeft/>
    </button>)}</div>}
  </div>;
}
