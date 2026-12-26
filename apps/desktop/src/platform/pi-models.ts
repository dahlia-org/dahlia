import { subscriptions, type ModelKeyProvider } from "../contract/assistant";
import { isGateway } from "../contract/gateway";
import { ModelUnavailable, type Model } from "../contract/provider";

export type PiCatalog = {models:Model[]; keyProviders?:ModelKeyProvider[]};

function names(value:unknown):value is string[] {
  return Array.isArray(value) && value.every(item=>typeof item==="string" && !!item);
}

export function connectedCatalog(input:unknown,saved:string[]|undefined):PiCatalog {
  const {models,accounts,keyProviders}=(input ?? {}) as Record<string,unknown>;
  if (!Array.isArray(models) || models.some(item=>typeof item?.provider!=="string" || typeof item.model!=="string" ||
    item.name!==undefined && typeof item.name!=="string") ||
    !names(accounts) || !names(keyProviders)) throw new ModelUnavailable("モデル一覧を取得できませんでした。");
  const connected=new Set(accounts.filter(id=>Object.hasOwn(subscriptions,id) || isGateway(id)));
  const providers=new Set(models.map(item=>item.provider));
  const registered=new Set(saved);
  const choices=[...new Set(keyProviders)].filter(id=>providers.has(id) && !isGateway(id) && id!=="openai-codex")
    .map(provider=>({provider,saved:registered.has(provider)}));
  for (const item of choices) if (item.saved) connected.add(item.provider);
  return {models:models.filter(item=>connected.has(item.provider) ||
    item.provider==="Pi" && isGateway(item.workspace) && typeof item.service==="string"),keyProviders:saved && choices};
}
