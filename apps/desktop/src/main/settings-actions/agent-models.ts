import { agentChoice, agentModelKinds, type AgentModelKind } from "../../contract/agent-model";
import { sameModel } from "../../contract/generation-models";
import type { Preferences } from "../../contract/preferences";
import { harnessName, thinkingLevels, type Model, type Thinking } from "../../contract/provider";
import type { AgentPreference } from "../../storage/preferences";
import { requireModel } from "../chat-model";
import { modelID } from "../../contract/model-visibility";
import { selectedModel } from "./models";
import type { Change, Setting } from "./setting";

export function agentModelSettings(agent:AgentPreference,models:Model[]):Setting[] {
  return agentModelKinds.flatMap(kind=>fields(agent,models,kind));
}

function fields(agent:AgentPreference,models:Model[],kind:AgentModelKind):Setting[] {
  const intake=kind==="intake";
  if (intake) models=models.filter(item=>harnessName(item)==="Pi");
  const common = {agent,page:"agent",applies:intake ? "intake" : "automation",defaultValue:"",
    terms:intake ? "取り込み元 MCP メール Slack intake source" : "スケジュール 予定 イベント schedule events"} as const;
  return [
    {...common,id:`agent.${kind}Model`,label:intake ? {ja:"取り込みの既定モデル",en:"Default intake model"} : {ja:"自動実行のモデル",en:"Automation model"},
      value:modelID({provider:agent[`${kind}Provider`],model:agent[`${kind}Model`]}),options:["",...models.map(modelID)],
      patch:value=>{
        const selected = selectedModel(models,value);
        return {[`${kind}Provider`]:selected?.provider ?? "",[`${kind}Model`]:selected?.model ?? ""};
      }},
    {...common,id:`agent.${kind}Effort`,label:intake ? {ja:"取り込みの推論強度",en:"Intake reasoning effort"} : {ja:"自動実行の推論強度",en:"Automation reasoning effort"},
      value:agent[`${kind}Thinking`],options:["",...thinkingLevels],patch:value=>({[`${kind}Thinking`]:value as Thinking | ""})},
  ];
}

export function agentModelChanges(previous:Preferences,models:Model[],requested:Change[],kind:AgentModelKind) {
  const agent = requested[0]!.setting.agent!;
  const resetting = requested.some(item=>item.setting.id===`agent.${kind}Model` && item.after==="");
  const changes = fields(agent,models,kind).map(setting=>{
    const explicit = requested.find(item=>item.setting.id===setting.id);
    if (explicit) return explicit;
    const clear = resetting && setting.id===`agent.${kind}Effort`;
    return {setting,before:setting.value!,after:clear ? "" : setting.value!,patch:clear ? setting.patch!("") : {}};
  });
  const next:AgentPreference = Object.assign({...agent},...changes.map(change=>change.patch));
  const choice = agentChoice(next,kind);
  if (choice) requireModel(models,choice);
  function matches(current:Preferences,available:Model[]) {
    if (!choice) return kind==="intake" || sameModel(previous,current);
    try { requireModel(available,choice); return true; }
    catch { return false; }
  }
  return {changes,matches};
}
