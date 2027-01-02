import type { Agent } from "../../contract/assistant";
import { chatToolPolicy, allowsAgentTool } from "../../contract/agent-tools";
import type { translate } from "../language-core";

export function agentRole(agent:Agent) {
  return agent.soul.split("\n").map(line=>line.trim()).find(line=>line && !line.startsWith("#"))?.slice(0,240);
}

export function starters(agent:Agent,t:typeof translate) {
  const policy = chatToolPolicy(agent);
  const tracking = agent.skills.includes("action-items") && agent.skills.includes("meeting-search");
  const examples:{icon:"Sparkles"|"ListChecks"|"Workflow"|"CalendarClock";text:string}[] = [{icon:"Sparkles", text:agent.soul.trim() ? t("何を任せられますか？ まず一つ例を見せてください。") : t("私に合う役割を一緒に決めてください。") }];
  if (tracking && allowsAgentTool(policy,"review_list")) examples.push({icon:"ListChecks",text:t("継続リストから今日が期限の宿題を教えてください。")});
  else if (!agent.paused && allowsAgentTool(policy,"thread_list")) examples.push({icon:"Workflow",text:t("進行中のタスクと、私の判断を待っているものを教えてください。")});
  if (allowsAgentTool(policy,"schedule")) examples.push({icon:"CalendarClock",text:tracking ? t("平日9時に会議の要約から継続リストを更新してください。") : t("平日9時に仕事を始めるためのチェック項目を届けてください。")});
  return examples;
}
