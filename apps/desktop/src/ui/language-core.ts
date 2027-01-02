import { createSignal } from "solid-js";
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

export const [language,setLanguage] = createSignal<DisplayLanguage>("ja");

export function translate(message: Message, ...values: (string | number)[]): string {
  const text = language() === "en" ? english[message] : message;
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
