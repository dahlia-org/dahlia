import { createSignal } from "solid-js";
import { language, requestError, translate } from "./language-core";

export function createLanguage() {
  return language;
}

export function createTranslator() {
  return translate;
}

export function createRequestError() {
  const [reason,setReason]=createSignal("");
  return [()=>requestError(reason()),(error:unknown)=>setReason(String(error))] as const;
}
