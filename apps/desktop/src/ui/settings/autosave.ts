import type { Preferences } from "../../contract/preferences";
import { mergePreferences, resolvePreferences, type PreferenceDraft } from "./preference-draft";

type Key = keyof Preferences;

export type SaveStatus =
  | {kind:"idle"}
  | {kind:"pending"; invalid?:string}
  | {kind:"saving"; snapshot:Preferences; baseline:Preferences}
  | {kind:"failed"; error:string};

export type Autosave = {draft?:PreferenceDraft; status:SaveStatus};

export type AutosaveEvent =
  | {type:"received"; preferences:Preferences}
  | {type:"applied"; change:(saved:Preferences)=>Preferences}
  | {type:"edit"; change:(value:Preferences)=>Preferences}
  | {type:"send"; invalid?:string}
  | {type:"saved"}
  | {type:"failed"; error:string}
  | {type:"resolve"; keepEdits:boolean}
  | {type:"discard"};

const idle:SaveStatus = {kind:"idle"};
const same = (left:unknown,right:unknown)=>JSON.stringify(left)===JSON.stringify(right);
const changedKeys = (snapshot:Preferences,baseline:Preferences)=>
  (Object.keys(snapshot) as Key[]).filter(key=>!same(snapshot[key],baseline[key]));

export function unsaved(draft:PreferenceDraft | undefined) {
  return !!draft && !same(draft.base,draft.value);
}

function after(draft:PreferenceDraft,status:SaveStatus):Autosave {
  if (status.kind==="saving") return {draft,status};
  return {draft,status:unsaved(draft) ? status.kind==="pending" ? status : {kind:"pending"} : status.kind==="failed" ? status : idle};
}

export function autosave(state:Autosave,event:AutosaveEvent):Autosave {
  const {draft,status} = state;
  if (event.type==="received") return after(mergePreferences(draft,event.preferences),status);
  if (!draft) return state;
  switch (event.type) {
    case "applied":
      return after({...draft,base:event.change(draft.base),value:event.change(draft.value)},status);
    case "edit": {
      const next = {...draft,value:event.change(draft.value)};
      return after(next,status.kind==="saving" || !unsaved(next) ? status : {kind:"pending"});
    }
    case "send":
      if (status.kind==="saving") return state;
      if (!unsaved(draft)) return {draft,status:idle};
      if (draft.conflicts.length) return {draft,status:{kind:"pending"}};
      if (event.invalid) return {draft,status:{kind:"pending",invalid:event.invalid}};
      return {draft,status:{kind:"saving",snapshot:draft.value,baseline:draft.base}};
    case "saved": {
      if (status.kind!=="saving") return state;
      const saved = Object.fromEntries(changedKeys(status.snapshot,status.baseline).map(key=>[key,status.snapshot[key]]));
      return after({...draft,base:{...draft.base,...saved}},idle);
    }
    case "failed": {
      if (status.kind!=="saving") return state;
      const value = {...draft.value};
      for (const key of changedKeys(status.snapshot,status.baseline)) {
        if (same(value[key],status.snapshot[key])) Object.assign(value,{[key]:draft.base[key]});
      }
      return {draft:{...draft,value},status:{kind:"failed",error:event.error}};
    }
    case "resolve":
      return after(resolvePreferences(draft,event.keepEdits),status);
    case "discard":
      return after(mergePreferences(undefined,draft.base),status.kind==="saving" ? status : idle);
  }
}
