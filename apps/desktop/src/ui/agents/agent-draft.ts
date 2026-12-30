import { defaultAvatar } from "../../contract/agent-avatar";
import type { BuiltinSkill, templates } from "../../contract/agents";
import { emptyMemory, type Agent } from "../../contract/assistant";
import type { ScheduleDraft } from "../../contract/tasks";
import { translate } from "../language";

export type Template = typeof templates[number];
export type AgentDraft = {agent:Omit<Agent,"skills"> & {skills:BuiltinSkill[]}; schedules:ScheduleDraft[]};

export function newAgentDraft(template?:Template):AgentDraft {
  const appearance=template ? {avatar:template.avatar,color:template.color} : defaultAvatar(crypto.randomUUID());
  return {
    agent:{id:"",revision:0,name:template?.name ?? "",...appearance,
      soul:template ? translate(template.soul) : "",skills:[...template?.skills ?? []],
      memory:emptyMemory,dreaming:false,paused:true},
    schedules:template?.schedules.map(item=>({...item,prompt:translate(item.prompt)})) ?? [],
  };
}
