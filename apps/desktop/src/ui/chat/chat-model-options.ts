import { sameModel } from "../../contract/generation-models";
import type { ModelOption } from "../../contract/model-visibility";
import { thinkingLevels, type ModelChoice, type Thinking } from "../../contract/provider";
import { modelDisplayName } from "../model-name";

export const modelPageSize=40;

export function chatModelOptions(catalog:ModelOption[],custom?:ModelChoice) {
  const visible=catalog.filter(item=>!item.hidden);
  if (!custom) return visible;
  const index=visible.findIndex(item=>sameModel(item,custom));
  if (index>=modelPageSize) visible.unshift(...visible.splice(index,1));
  return visible;
}

export function reasoningSteps(item?:ModelOption):(Thinking|undefined)[] {
  const levels=thinkingLevels.filter(level=>item?.levels?.includes(level));
  return levels.some(level=>level!=="off") ? [undefined,...levels] : [];
}

export function chatModelChoice(item:ModelOption,previous?:ModelChoice):ModelChoice {
  const {provider,model}=item;
  return sameModel(item,previous) && previous?.thinking && item.levels?.includes(previous.thinking)
    ? {provider,model,thinking:previous.thinking} : {provider,model};
}

export function modelDisambiguation(items:ModelOption[]) {
  const providers=new Map<string,Set<string>>();
  const repeated=new Set<string>();
  for (const item of items) {
    const name=modelDisplayName(item);
    const seen=providers.get(name) ?? new Set<string>();
    if (seen.has(item.provider)) repeated.add(name);
    seen.add(item.provider);
    providers.set(name,seen);
  }
  return (item:ModelOption)=>{
    const name=modelDisplayName(item);
    const multiple=(providers.get(name)?.size ?? 0)>1;
    if (repeated.has(name)) return multiple ? `${item.provider} / ${item.model}` : item.model;
    return multiple ? item.provider : undefined;
  };
}
