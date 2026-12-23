import type { Request } from "./request";

export type PluginSource = {kind:"npm"; name:string; version:string} | {kind:"git"; url:string; ref?:string};
export type PluginResource = {kind:"skill" | "prompt"; name:string; description:string; body:string};
export type PluginPackage = {name:string; version:string; resources:PluginResource[]};
export type PluginInfo = {id:string; source:string; name:string; version:string; enabled:boolean; skills:number; prompts:number};
export type PluginCommand = Omit<PluginResource,"body"> & {id:string; plugin:string};

export type PluginChatRequests = {
  pluginCommands: Request<{}, PluginCommand[]>;
  pluginText: Request<{id:string}, string>;
};

export type PluginSettingsRequests = {
  chatPlugins: Request<{}, PluginInfo[]>;
  inspectPlugin: Request<{id:string; source:string}, PluginPackage>;
  cancelPlugin: Request<{id:string}>;
  installPlugin: Request<{id:string}, PluginInfo[]>;
  changePlugin: Request<{id:string; action:"enable" | "disable" | "remove"; expected:boolean}, PluginInfo[]>;
};

export const pluginLimit = 32;
export const pluginResourceLimit = 64;
export const pluginTextLimit = 16_000;
export const pluginSizeLimit = 256 * 1024;
const builtins = new Set(["pi-web-access", "pi-auto-review", "pi-hermes-skills", "pi-mcp-elicitation", "pi-session-slim", "pi-mcp-events", "pi-otel-exporter"]);

export function pluginName(value:unknown): value is string {
  return typeof value === "string" && value.length <= 214 && /^(?:@[a-z0-9][a-z0-9._-]*\/)?[a-z0-9][a-z0-9._-]*$/i.test(value)
    && !builtins.has(value.toLowerCase());
}

export function pluginSource(value: string): PluginSource {
  const source = typeof value === "string" ? value.trim() : "";
  if (source.length <= 512 && !/[\s\\\x00-\x1f\x7f]/.test(source)) {
    const npm = /^npm:((?:@[a-z0-9][a-z0-9._-]*\/)?[a-z0-9][a-z0-9._-]*)(?:@([a-zA-Z0-9][a-zA-Z0-9._+-]{0,80}))?$/.exec(source);
    if (npm && pluginName(npm[1])) return {kind:"npm", name:npm[1], version:npm[2] ?? "latest"};
    const git = /^(?:git:(?:https:\/\/)?|https:\/\/)([a-zA-Z0-9.-]+\.[a-zA-Z]{2,}(?:\/[a-zA-Z0-9_-][a-zA-Z0-9._-]*){2,})(?:[#@]([a-zA-Z0-9_][a-zA-Z0-9._/-]*))?$/.exec(source);
    if (git && !source.includes("..")) return {kind:"git", url:`https://${git[1]}`, ref:git[2]};
  }
  throw new Error("npm:パッケージ名 または公開 Git リポジトリの HTTPS URL を指定してください。組み込みプラグインは追加できません。");
}
