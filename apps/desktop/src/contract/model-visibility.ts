import { isGateway } from "./gateway";
import type { Model } from "./provider";

export type ModelVisibility = Record<string,boolean>;
export type ModelOption = Model & {hidden?:boolean};

export function modelID({provider,model}:Model) {
  return model ? `${provider}/${model}` : "";
}

export function checkedModelVisibility(input:unknown):ModelVisibility {
  const invalid = () => new Error("モデルの表示設定を確認してください。");
  if (!input || typeof input!=="object" || ![Object.prototype,null].includes(Object.getPrototypeOf(input))) throw invalid();
  const entries = Object.entries(input);
  if (entries.length>10000 || entries.some(([key,value])=>typeof value!=="boolean" || key.length>1024 ||
    !/^[^/\s]+\/.+$/u.test(key) || /[\p{Cc}\p{Cf}]/u.test(key))) throw invalid();
  return Object.fromEntries(entries.sort(([left],[right])=>left<right ? -1 : left>right ? 1 : 0));
}

export function modelCatalog(models:Model[], visibility:ModelVisibility):ModelOption[] {
  const defaults = new Map<string,Model>();
  const visible = new Set<string>();
  for (const item of models) {
    const current = defaults.get(item.provider);
    if (!current || !current.defaultVisible && item.defaultVisible) defaults.set(item.provider,item);
  }
  const catalog = models.map(item=>{
    const fallback = defaults.get(item.provider)!;
    const standard = fallback.defaultVisible ? !!item.defaultVisible : !isGateway(item.provider) || item===fallback;
    const shown = visibility[modelID(item)] ?? standard;
    if (shown) visible.add(item.provider);
    return {...item,defaultVisible:standard,hidden:!shown};
  });
  for (const item of catalog) {
    if (!visible.has(item.provider) && item.defaultVisible && isGateway(item.provider)) {
      item.hidden = false;
      visible.add(item.provider);
    }
  }
  return catalog;
}

export function visibleModels(models:Model[], visibility:ModelVisibility) {
  return modelCatalog(models,visibility).filter(item=>!item.hidden);
}

export function toggleVisibility(visibility:ModelVisibility, catalog:ModelOption[], item:ModelOption):ModelVisibility {
  const next = {...visibility};
  const shown = catalog.filter(other=>other.provider===item.provider && !other.hidden);
  if (isGateway(item.provider) && !item.hidden && shown.length<=1) return visibility;
  for (const other of shown) {
    if (next[modelID(other)]===false) delete next[modelID(other)];
  }
  if (!!item.hidden===item.defaultVisible) delete next[modelID(item)];
  else next[modelID(item)] = !!item.hidden;
  return checkedModelVisibility(next);
}
