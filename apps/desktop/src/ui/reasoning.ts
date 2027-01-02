import { harnessName, type Model, type ModelChoice, type Thinking } from "../contract/provider";
import type { ModelOption } from "../contract/model-visibility";
import { defaultWorkspaceName, isGateway } from "../contract/gateway";
import { sameModel } from "../contract/generation-models";
import { translate, type Message } from "./language-core";

export const intensity:Record<Thinking,Message> = {
  off:"推論なし", minimal:"最小", low:"低", medium:"中", high:"高", xhigh:"非常に高い", max:"最大",
};

export function modelName({provider,model,workspace,service}:Model) {
  if (workspace && service) return `Dahlia / ${workspace} / ${service}`;
  return isGateway(provider) ? `Pi / ${provider} / ${model}` : `${provider} / ${model}`;
}

export function modelDetail(item:ModelOption,name:string) {
  if (item.workspace && item.service) return `${item.workspaceName ?? defaultWorkspaceName(item.workspace)}/${item.service}`;
  if (item.workspace || isGateway(item.provider)) return modelName(item);
  if (harnessName(item)!=="Pi") return name===item.model ? "" : item.model;
  return name===item.model ? item.provider : modelName(item);
}

export function availableDestination(models:Model[] | undefined,destination?:ModelChoice) {
  const model=models?.find(item=>sameModel(item,destination));
  return !!model && (!destination?.thinking || !!model.levels?.includes(destination.thinking));
}

export function resolveDestination(choice:ModelChoice,catalog?:Model[]) {
  if (choice.provider!=="Pi" || !choice.model.startsWith("unity-")) return choice;
  const route=catalog?.find(item=>sameModel(item,choice));
  if (route?.workspace && route.service) return {...route,thinking:choice.thinking};
}

export function destinationLabel(choice:ModelChoice|null,catalog:Model[]|undefined) {
  if (!choice) return modelLabel(null);
  const resolved=resolveDestination(choice,catalog);
  return resolved ? modelLabel(resolved) : translate(catalog ? "利用不可" : "読み込み中…");
}

export function modelLabel(choice:ModelChoice | null) {
  if (!choice) return translate("未設定");
  const label = modelName(choice);
  return choice.thinking ? `${label} · ${translate(intensity[choice.thinking])}` : label;
}
