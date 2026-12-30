import { join } from "node:path";
import { avatarFor } from "../contract/agent-avatar";
import type { AgentPackageRequests, AgentPackageReview, BotInput } from "../contract/agent-packages";
import type { DisplayLanguage } from "../contract/appearance";
import type { Handlers } from "../contract/request";
import { collectPackageFiles, readAgentPackage, writeAgentPackage } from "../platform/agent-archive";
import { installPackageHome } from "../platform/agent-install";
import { parsePackage, type ParsedPackage } from "../storage/agent-package/contents";
import { exportPlan } from "../storage/agent-package/export";
import { packageSchedules } from "../storage/agent-package/schedule";
import type { AssistantStore } from "../storage/assistant";

type Services = {
  root:string; helper:string; assistant:AssistantStore; chooseSource:()=>Promise<string | undefined>; readUrl:(url:string,signal:AbortSignal)=>Promise<BotInput>;
  chooseDirectory:()=>Promise<string | undefined>; show:(path:string)=>void; idle:()=>void; changed:(id:string)=>void;
};
type Review = {token:string; language:DisplayLanguage; agent?:string; contents:ParsedPackage};
const expired = () => new Error("パッケージをもう一度確認してください。");

function describe({token, language, contents}: Review): AgentPackageReview {
  const {definition, files, unsupported, note} = contents;
  const {identity, version, skills, tools, views, connectors} = definition;
  const {schedules, inactive, retained} = packageSchedules(definition, language);
  return {token, ...avatarFor({id:definition.id,...identity}), name:identity.name, summary:identity.summary[language] ?? identity.summary.en, version, skills, tools, schedules, inactive,
    unsupported, note, intake:retained.map(({name,intervalMinutes:minutes,instructions,options})=>({name,minutes,
      instructions:[instructions,options.conditions && JSON.stringify(options.conditions),options.action].filter(Boolean).join("\n")})),
    commands:views.flatMap(view => view.command ? [view.command] : []), connectors:connectors.map(item => item.name),
    files:Array.from(files, ([path, data]) => ({path, size:data.byteLength})).sort((first, second) => first.path.localeCompare(second.path))};
}

function preview(contents: ParsedPackage, path: string, offset: number) {
  const data = contents.files.get(path);
  if (!data || !Number.isSafeInteger(offset) || offset < 0 || offset > data.length || (offset && (data[offset] & 192) === 128)) throw expired();
  let end = Math.min(offset + 16384, data.length);
  while (end < data.length && (data[end] & 192) === 128 && end > offset) end--;
  if (end === offset && offset !== data.length) return null;
  try {
    const text = new TextDecoder("utf-8", {fatal:true, ignoreBOM:true}).decode(data.subarray(offset, end));
    if (text.includes("\0")) return null;
    return {text, next:end < data.length ? end : undefined};
  } catch { return null; }
}

export function agentPackages(services: Services) {
  const {assistant, helper, root, idle} = services;
  let pending: Review | undefined;
  let active: {requestId?:string; controller:AbortController} | undefined;
  async function exclusive<Result>(run: (signal:AbortSignal) => Promise<Result>, requestId?:string) {
    if (active) throw expired();
    idle();
    const operation = {requestId, controller:new AbortController()};
    active = operation;
    try { return await run(operation.controller.signal); } finally { if (active === operation) active = undefined; }
  }
  function requireReview(token: string) {
    if (!pending || token !== pending.token) throw expired();
    return pending;
  }
  const requests: Handlers<AgentPackageRequests> = {
    reviewAgentPackage: ({language, agent, url, requestId}) => exclusive(async signal => {
      if ((language !== "en" && language !== "ja") || (url !== undefined && (typeof url !== "string" || url.length > 2048 || agent !== undefined))) throw expired();
      pending = undefined;
      let contents: ParsedPackage;
      if (agent !== undefined) {
        const plan = exportPlan(assistant, agent);
        contents = plan.finish(await collectPackageFiles(plan.root, plan.paths, true));
      } else if (url !== undefined) {
        const input = await services.readUrl(url,signal);
        if (signal.aborted) return null;
        contents = parsePackage(input);
      } else {
        const source = await services.chooseSource();
        if (!source) return null;
        idle();
        contents = parsePackage(await readAgentPackage(helper, source));
      }
      const review = {token:crypto.randomUUID(), language, agent, contents};
      const result = describe(review);
      pending = review;
      return result;
    }, url === undefined ? undefined : requestId),
    previewAgentFile: ({token, path, offset}) => preview(requireReview(token).contents, path, offset),
    discardAgentPackage: input => {
      if ("token" in input) {
        if (!active && pending?.token === input.token) pending = undefined;
      } else if (typeof input.requestId === "string" && active?.requestId === input.requestId) {
        active.controller.abort();
        active = undefined;
      }
    },
    importAgentPackage: ({token, name, selected}) => exclusive(async () => {
      const {contents, language, agent} = requireReview(token);
      if (agent !== undefined) throw expired();
      const id = await installPackageHome(root, contents.files, id => {
        idle();
        return assistant.installPackage(id, {contents, language, name, selected});
      });
      pending = undefined;
      services.changed(id);
      return id;
    }),
    exportAgentPackage: ({token}) => exclusive(async () => {
      const {contents, agent} = requireReview(token);
      if (!agent) throw expired();
      const directory = await services.chooseDirectory();
      if (!directory) return false;
      idle();
      assistant.agent(agent);
      const destination = join(directory, `${contents.definition.id}.tar.gz`);
      await writeAgentPackage(helper, destination, contents.files);
      pending = undefined;
      services.show(destination);
      return true;
    }),
  };
  return {requests, get busy() { return !!active; }};
}
