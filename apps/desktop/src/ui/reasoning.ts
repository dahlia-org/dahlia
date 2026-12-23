import { harnessName, type ModelChoice, type Thinking } from "../contract/provider";
import { isGateway } from "../contract/gateway";
import { translate, type Message } from "./language";

export const intensity:Record<Thinking,Message> = {
  off:"推論なし", minimal:"最小", low:"低", medium:"中", high:"高", xhigh:"非常に高い", max:"最大",
};

export function modelName({provider,model}:ModelChoice) {
  return isGateway(provider) ? `${model} / ${provider}` : `${provider} / ${model}`;
}

export function modelDetail(item:ModelChoice,name:string) {
  if (harnessName(item)!=="Pi") return name===item.model ? "" : item.model;
  return name===item.model ? item.provider : modelName(item);
}

export function modelLabel(choice:ModelChoice | null) {
  if (!choice) return translate("未設定");
  const label = modelName(choice);
  return choice.thinking ? `${label} · ${translate(intensity[choice.thinking])}` : label;
}
