import { defaultWorkspaceName, isGateway } from "./gateway";
import type { Model } from "./provider";

export type ModelVisibility = Record<string,boolean>;
export type ModelOption = Model & {hidden?:boolean;workspaceName?:string};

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

// Compare rendered labels, keeping the stored spelling and account IDs intact.
export function duplicateWorkspaceLabels(labels:Map<string,string>) {
  const owners=new Map<string,string>();
  const duplicates=new Set<string>();
  for (const [id,label] of labels) {
    const key=label.normalize("NFKC").trim().replace(/\s+/gu," ").toLowerCase();
    const first=owners.get(key);
    if (first===undefined) owners.set(key,id);
    else {duplicates.add(first);duplicates.add(id);}
  }
  return duplicates;
}

export function modelCatalog(models:ModelOption[], visibility:ModelVisibility, names?:Record<string,string>):ModelOption[] {
  const defaults = new Map<string,Model>();
  const visible = new Set<string>();
  for (const item of models) {
    const current = defaults.get(item.provider);
    if (!current || !current.defaultVisible && item.defaultVisible) defaults.set(item.provider,item);
  }
  const labels=new Map<string,string>();
  const catalog = models.map(item=>{
    const fallback = defaults.get(item.provider)!;
    const standard = fallback.defaultVisible ? !!item.defaultVisible : !isGateway(item.provider) || item===fallback;
    const shown = visibility[modelID(item)] ?? standard;
    if (shown) visible.add(item.provider);
    const option:ModelOption={...item,defaultVisible:standard,hidden:!shown};
    if (item.workspace) {
      const name=names?.[item.workspace] ?? item.workspaceName ?? defaultWorkspaceName(item.workspace);
      option.workspaceName=name;
      labels.set(item.workspace,name);
    }
    return option;
  });
  const duplicates=duplicateWorkspaceLabels(labels);
  for (const item of catalog) {
    if (item.workspace && duplicates.has(item.workspace)) item.workspaceName+=` (${item.workspace})`;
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
  return setModelsVisible(visibility,catalog,[item],!!item.hidden);
}

export function setModelsVisible(visibility:ModelVisibility, catalog:ModelOption[], matches:ModelOption[], visible:boolean):ModelVisibility {
  const next = {...visibility};
  const providers = new Set(matches.map(item=>item.provider));
  const remaining = new Map<string,number>();
  for (const item of catalog) {
    if (item.hidden || !providers.has(item.provider)) continue;
    remaining.set(item.provider,(remaining.get(item.provider) ?? 0)+1);
    // Keep a gateway's rescued default visible when another model becomes available.
    if (visible && next[modelID(item)]===false) delete next[modelID(item)];
  }
  for (let i=matches.length-1;i>=0;i--) {
    const item=matches[i]!;
    if (visible===!item.hidden) continue;
    if (!visible && isGateway(item.provider)) {
      const count=remaining.get(item.provider) ?? 0;
      if (count<=1) continue;
      remaining.set(item.provider,count-1);
    }
    if (visible===item.defaultVisible) delete next[modelID(item)];
    else next[modelID(item)]=visible;
  }
  return checkedModelVisibility(next);
}
