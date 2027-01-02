import { defaultAvatar } from "../../contract/agent-avatar";
import type { BuiltinSkill, templates } from "../../contract/agents";
import { emptyMemory, type Agent } from "../../contract/assistant";
import type { ScheduleDraft } from "../../contract/tasks";
import { translate } from "../language-core";

export type Template = typeof templates[number];
export type AgentDraft = {
  agent:Omit<Agent,"skills"|"soul"> & {skills:BuiltinSkill[]};
  description:string;
  work?:{purpose:string; heading:string; source:string};
  limits:string;
  schedules:ScheduleDraft[];
};

export function newAgentDraft(template?:Template):AgentDraft {
  const appearance=template ? {avatar:template.avatar,color:template.color} : defaultAvatar(crypto.randomUUID());
  return {
    agent:{id:"",revision:0,name:template?.name ?? "",...appearance,skills:[...template?.skills ?? []],
      memory:emptyMemory,dreaming:false,paused:true},
    description:template ? translate(template.instructions) : "",
    work:template && {
      heading:translate("仕事の進め方"),
      purpose:translate(template.purpose),
      source:translate("テンプレート「{0}」から作成しました。",template.name),
    },
    limits:`## ${translate("禁止事項")}\n\n- ${translate("ユーザーの承認なしに外部へ送信しない。")}\n- ${translate("ユーザーの承認なしに外部のデータやシステムを変更しない。")}`,
    schedules:template?.schedules.map(item=>({...item,prompt:translate(item.prompt)})) ?? [],
  };
}

const oneLine=(text:string)=>text.trim().replace(/\s+/g," ");

export function initialSoul(draft:AgentDraft,name:string,description:string) {
  const text=oneLine(description);
  const {work,limits}=draft;
  const unchanged=work && text===oneLine(draft.description);
  const purpose=unchanged || !text ? work?.purpose : text;
  if (!purpose) return "";
  const heading=name.trim().replace(/[\\`*_~\[\]<&#]/g,"\\$&");
  const sections=[`# ${heading}`,purpose];
  if (work) {
    const steps=unchanged ? [draft.description,work.source] : [work.source];
    sections.push(`## ${work.heading}`,steps.map(step=>`- ${step}`).join("\n"));
  }
  return [...sections,limits].join("\n\n");
}
