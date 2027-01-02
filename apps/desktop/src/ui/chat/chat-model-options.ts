import type { Conversation } from "../../contract/assistant";
import { sameModel } from "../../contract/generation-models";
import { duplicateWorkspaceLabels, type ModelOption } from "../../contract/model-visibility";
import { thinkingLevels, type ModelChoice, type Thinking } from "../../contract/provider";
import { modelDisplayName } from "../model-name";
import { defaultWorkspaceName, isGateway } from "../../contract/gateway";

export const modelPageSize=40;

export function accountID({workspace,provider}:ModelOption) {
  return workspace ? `unity:${workspace}` : `provider:${provider}`;
}

export function modelAccounts(items:ModelOption[]) {
  const accounts=new Map<string,{label:string;host?:string;short?:string;logo?:string;models:ModelOption[]}>();
  const labels=new Map<string,string>();
  for (const item of items) {
    if (item.hidden) continue;
    const {workspace,provider}=item;
    const id=accountID(item);
    let account=accounts.get(id);
    if (!account) {
      const host=workspace ?? (isGateway(provider) ? provider : undefined);
      const label=workspace ? "Databricks" : host ? "Pi Gateway" : provider==="openai-codex" ? "ChatGPT" :
        provider==="anthropic" ? "Claude" : provider;
      const logo=host ? "Databricks" : provider==="openai-codex" || provider==="anthropic" ? provider : undefined;
      account={label,host,short:host && (item.workspaceName ?? defaultWorkspaceName(host)),logo,models:[]};
      accounts.set(id,account);
      if (account.short) labels.set(id,account.short);
    }
    account.models.push(item);
  }
  for (const id of duplicateWorkspaceLabels(labels)) {
    const account=accounts.get(id)!;
    account.short=`${account.label} · ${account.host}`;
  }
  return accounts;
}

export function chatModelOptions(catalog:ModelOption[],custom?:ModelChoice,favorites=0) {
  const visible=catalog.filter(item=>!item.hidden);
  if (!custom) return visible;
  const index=visible.findIndex(item=>sameModel(item,custom));
  if (index>=modelPageSize) visible.splice(Math.min(favorites,modelPageSize-1),0,...visible.splice(index,1));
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

export function modelAccountLabel(item:ModelOption,accounts:ReturnType<typeof modelAccounts>) {
  const account=accounts.get(accountID(item));
  if (!account) return;
  const {short,label,models}=account;
  const source=short ?? label;
  const name=modelDisplayName(item);
  return models.some(other=>!sameModel(other,item) && modelDisplayName(other)===name)
    ? `${source} · ${item.service ?? item.model}` : source;
}

export function chatSelection(data:Conversation,thread:string|undefined,override:ModelChoice|null|undefined,catalog?:ModelOption[]) {
  const recent=thread==="" ? data.recentModel : undefined;
  const available=recent && catalog?.find(item=>!item.hidden && sameModel(item,recent));
  const initialModel=available && recent ? {...recent,thinking:recent.thinking && available.levels?.includes(recent.thinking) ? recent.thinking : undefined}
    : recent && !catalog ? undefined : data.defaultModel;
  const choice = override===undefined ? data.choice : override;
  const selectedModel=choice ?? initialModel;
  return {initialModel,choice,selectedModel};
}
