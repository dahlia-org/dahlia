import { translate } from "../language-core";
import { checkedWeights } from "../../contract/search";
import type { Preferences } from "../../contract/preferences";
import { mergePreferences, preferenceGroups, resolvePreferences, type PreferenceDraft } from "./preference-draft";


export type SaveStatus =
  | {kind:"idle"}
  | {kind:"pending"; invalid?:string}
  | {kind:"saving"; snapshot:Preferences; baseline:Preferences}
  | {kind:"failed"; error:string};

export type Autosave = {draft?:PreferenceDraft; status:SaveStatus; exit?:"waiting"|"blocked"};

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
export function unsaved(draft:PreferenceDraft | undefined) {
  return !!draft && !same(draft.base,draft.value);
}

function after(draft:PreferenceDraft,status:SaveStatus):Autosave {
  if (status.kind==="saving") return {draft,status};
  return {draft,status:unsaved(draft) ? status.kind==="pending" ? status : {kind:"pending"} : status.kind==="failed" ? status : idle};
}

export function autosave(state:Autosave,event:AutosaveEvent | {type:"leave"} | {type:"stay"}):Autosave {
  if (event.type==="stay") return {...state,exit:undefined};
  if (state.exit==="blocked" && (event.type==="send" || event.type==="leave")) return state;
  if (event.type==="leave") return {...state,exit:"waiting"};
  const next = reduceDraft(state,event);
  if (!state.exit || event.type==="discard") return next;
  const {draft,status}=next;
  if (status.kind==="failed" && !unsaved(draft)) return next;
  const blocked = status.kind!=="saving" && unsaved(draft) &&
    (state.exit==="blocked" || draft?.conflicts.length || status.kind==="failed" || status.kind==="pending" && status.invalid);
  return {...next,exit:blocked ? "blocked" : "waiting"};
}

function reduceDraft(state:Autosave,event:AutosaveEvent):Autosave {
  const {draft,status} = state;
  if (event.type==="received") {
    return after(mergePreferences(draft,event.preferences,status.kind==="saving" ? status : undefined),status);
  }
  if (!draft) return state;
  switch (event.type) {
    case "applied":
      return after({...draft,base:event.change(draft.base),value:event.change(draft.value)},status);
    case "edit": {
      const next = {...draft,value:event.change(draft.value)};
      return after(next,status.kind==="saving" || !unsaved(next) ? status : {kind:"pending"});
    }
    case "send": {
      if (status.kind==="saving") return state;
      if (!unsaved(draft)) return {draft,status:idle};
      if (draft.conflicts.length) return {draft,status:{kind:"pending"}};
      if (event.invalid) return {draft,status:{kind:"pending",invalid:event.invalid}};
      for (const key of ["summaryPrompt","language"] as const) {
        if (!draft.value[key].trim()) {
          const label=translate(key==="summaryPrompt" ? "要約の指示" : "回答言語");
          return {draft,status:{kind:"pending",invalid:translate("「{0}」を入力してください。",label)}};
        }
      }
      const snapshot = {...draft.value,searchWeights:checkedWeights(draft.value.searchWeights)};
      const next = {...draft,value:snapshot};
      if (!unsaved(next)) return {draft:next,status:idle};
      return {draft:next,status:{kind:"saving",snapshot,baseline:draft.base}};
    }
    case "saved":
    case "failed": {
      if (status.kind!=="saving") return state;
      const success = event.type==="saved";
      const current = success ? draft.base : draft.value;
      const expected = success ? status.baseline : status.snapshot;
      const replacement = success ? status.snapshot : draft.base;
      const result = {...current};
      for (const group of preferenceGroups(status.snapshot)) {
        if (group.some(key=>draft.conflicts.includes(key) || !same(current[key],expected[key]))) continue;
        for (const key of group) {
          if (!same(status.snapshot[key],status.baseline[key])) Object.assign(result,{[key]:replacement[key]});
        }
      }
      if (success) return after({...draft,base:result},idle);
      return {draft:{...draft,value:result},status:{kind:"failed",error:event.error}};
    }
    case "resolve":
      if (status.kind==="saving") return state;
      return after(resolvePreferences(draft,event.keepEdits),status);
    case "discard":
      return after(mergePreferences(undefined,draft.base),status.kind==="saving" ? status : idle);
  }
}
