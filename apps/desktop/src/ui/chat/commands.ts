import type { PluginCommand } from "../../contract/chat-plugins";
import { translate } from "../language-core";

export type Item = {name:string; label:string; plugin?:PluginCommand};

export function matchingCommands(input:string, skills:Item[], canCompact=false, plugins:PluginCommand[]=[]):Item[] {
  if (!/^\/[^\s]*$/.test(input)) return [];
  const normalize = (value:string)=>value.normalize("NFKC").toLowerCase();
  const term = normalize(input.slice(1));
  return [
    {name:"/clear",label:translate("新しいセッション")},
    ...(canCompact ? [{name:"/compact",label:translate("会話を圧縮")}] : []),
    {name:"/learn",label:translate("手順を提案")},
    ...skills.map(({name,label})=>({name:`/skill:${name}`,label})),
    ...plugins.map(plugin => ({name:`/plugin:${plugin.name}`,plugin,
      label:`${plugin.plugin} · ${translate(plugin.kind === "skill" ? "スキル" : "プロンプト")} · ${plugin.description}`})),
  ].filter(({name,label})=>normalize(`${name} ${label}`).includes(term)).slice(0,50);
}

export function pluginDraft(command:PluginCommand, body:string, question:string) {
  return `[${command.plugin} · ${command.name}]\n${body}\n\n${question}`;
}

export function positionCommands(popup:HTMLDivElement,anchor:HTMLTextAreaElement) {
  function position() {
    const rect = anchor.getBoundingClientRect();
    const above = rect.top>=Math.min(260,innerHeight-rect.bottom);
    popup.style.left = `${Math.max(8,Math.min(rect.left, innerWidth-popup.offsetWidth-8))}px`;
    popup.style.maxHeight = `${Math.max(64,Math.min(260,(above ? rect.top : innerHeight-rect.bottom)-16))}px`;
    popup.style.top = `${above ? rect.top-popup.offsetHeight-6 : rect.bottom+6}px`;
  }
  popup.showPopover();
  const observer = new ResizeObserver(position);
  observer.observe(popup);
  observer.observe(anchor);
  position();
  window.addEventListener("resize",position);
  window.addEventListener("scroll",position,true);
  return ()=>{
    observer.disconnect();
    window.removeEventListener("resize",position);
    window.removeEventListener("scroll",position,true);
    popup.hidePopover();
  };
}
