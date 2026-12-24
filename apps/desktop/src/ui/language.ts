import { useSyncExternalStore } from "react";
import type { DisplayLanguage } from "../contract/appearance";
import { assistant } from "./messages/assistant";
import { chatWork } from "./messages/chat-work";
import { recording } from "./messages/recording";
import { settings } from "./messages/settings";
import { workspace } from "./messages/workspace";
import { projects } from "./messages/projects";
import { intake } from "./messages/intake";

export const english = {...workspace, ...projects, ...assistant, ...chatWork, ...recording, ...settings, ...intake};
export type Message = keyof typeof english;

let current: DisplayLanguage = "ja";
const listeners = new Set<() => void>();

export function setLanguage(language: DisplayLanguage) {
  if (language === current) return;
  current = language;
  for (const listener of listeners) listener();
}

function subscribe(listener: () => void) {
  listeners.add(listener);
  return () => listeners.delete(listener);
}

export const language = () => current;
export const useDisplayLanguage = () => useSyncExternalStore(subscribe, language);

export function translate(message: Message, ...values: (string | number)[]): string {
  const text = current === "en" ? english[message] : message;
  return values.length ? text.replace(/\{(\d+)\}/g, (_, index) => String(values[index])) : text;
}

export function projectLabel(name: string | null) {
  const unassigned = translate("未分類");
  if (name === null) return unassigned;
  return name === unassigned || name.startsWith('"') ? `"${name}"` : name;
}

export function requestError(reason: unknown) {
  const message = String(reason).replace(/^(?:Error: )+/, "");
  return Object.hasOwn(english, message) ? translate(message as Message) : message;
}
