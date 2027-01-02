import { skills, type BuiltinSkill, type Skill, type SkillEntry } from "../contract/agents";
import { translate } from "./language-core";

export const builtins=()=>(Object.keys(skills) as BuiltinSkill[]).map(name=>({key:name,name,label:translate(skills[name].name)}));

export function skillChoices(items:SkillEntry[]) {
  const choices:{key:Skill;name:string;label:string}[]=[...builtins(),...items.filter(item=>!item.archived)
    .map(item=>({key:`user:${item.name}` as const,name:item.name,label:`${item.name} · ${item.description}`}))];
  return choices;
}
