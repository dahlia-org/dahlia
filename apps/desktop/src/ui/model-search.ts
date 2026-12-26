import { modelID, type ModelOption } from "../contract/model-visibility";
import { modelDisplayName } from "./model-name";

export function searchModels(choices:ModelOption[],query:string) {
  const words = query.trim().normalize("NFKC").toLowerCase().split(/\s+/);
  if (!words[0]) return choices;
  return choices.filter(item=>{
    const name = [modelDisplayName(item),modelID(item),item.service,item.workspace,item.workspaceName].join(" ").normalize("NFKC").toLowerCase();
    return words.every(word=>name.includes(word));
  });
}
