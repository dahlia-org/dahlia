import type { AgentToolPolicy } from "../../contract/agent-tools";
import type { AgentView } from "../../contract/agent-views";
import { calendarConditions, calendarEvents, validEventLead } from "../../contract/calendar-signals";
import { slackScopes, triggerOptions } from "../../contract/intake";
import { validatedViews } from "../agent-home";

type Text = {en:string; ja?:string};
type Connector = {id:string; name:string; kind:"meetings"|"calendar"|"mcp"|"webSearch"; required:boolean; purpose:Text};
export type Timer = {id:string; name:Text; schedule:string; prompt:Text};
export type Source = {
  id:string; name:string; kind:"meeting"|"calendar"|"mcp"; connector?:string; instructions:string;
  intervalMinutes:number; leadHours?:number; dailyAt?:string; service:string; options:Record<string,unknown>;
};
export type Definition = {
  schemaVersion:2; id:string; version:string; identity:{name:string; summary:Text; avatar:string; color:string};
  connectors:Connector[]; tools:AgentToolPolicy; skills:string[]; automation:{sources:Source[]; schedules:Timer[]}; views:AgentView[];
};

export const invalid = () => new Error("Bot の定義、ファイル構成、容量を確認してください。Dahlia の schema 2 と Orca Bots の schema 1 に対応しています。");

function key(value: string) {
  if (typeof value !== "string" || !/^[a-z0-9_-]{1,100}$/.test(value)) throw invalid();
  return value;
}

function label(value: string, limit = 512) {
  if (typeof value !== "string" || !value.trim() || value.length > limit || /[\p{Cc}\p{Cf}]/u.test(value)) throw invalid();
  return value;
}

function text(value: Text, limit = 4096) {
  const check = (body: string) => {
    if (typeof body !== "string" || !body.trim() || body.length > limit) throw invalid();
    return body;
  };
  return {en:check(value.en), ja:value.ja === undefined ? undefined : check(value.ja)};
}

function unique<T extends {id:string}>(items: T[]) {
  if (items.length > 32 || new Set(items.map(item => key(item.id))).size !== items.length) throw invalid();
  return items;
}

function patterns(items: string[]) {
  if (!Array.isArray(items) || items.length > 256 || items.some(value => typeof value !== "string" || !value ||
      Buffer.byteLength(value) > 256 || /[\s\p{Cc}\p{Cf}]/u.test(value))) throw invalid();
  return items;
}

export function toolPolicy(tools: AgentToolPolicy): AgentToolPolicy {
  if (!tools || !tools.workers) throw invalid();
  return {allowed:tools.allowed == null ? undefined : patterns(tools.allowed), denied:patterns(tools.denied),
    workers:{denied:patterns(tools.workers.denied)}};
}

function connector(input: Connector | string): Connector {
  const item = typeof input === "string" ? {id:input} as Partial<Connector> : input;
  const id = key(item.id!);
  const name = label(item.name ?? id);
  const kind = item.kind ?? "mcp";
  const required = item.required ?? true;
  if (!["mcp","meetings","calendar","webSearch"].includes(kind) || typeof required !== "boolean") throw invalid();
  return {id, name, kind, required, purpose:text(item.purpose ?? {en:name})};
}

function source(item: Source, connectors: Connector[]): Source {
  const {kind, connector, instructions, intervalMinutes, leadHours, dailyAt, service} = item;
  if (!["meeting","calendar","mcp"].includes(kind) || typeof instructions !== "string" || instructions.length > 32000 ||
      !Number.isSafeInteger(intervalMinutes) || intervalMinutes < 5 || typeof service !== "string" ||
      !item.options || typeof item.options !== "object" || Array.isArray(item.options)) throw invalid();
  const options: Record<string, unknown> = {};
  for (const field of ["addressedOnly","acceptedOnly","includeSeriesSummaries","meetingStarted","meetingEnded","waitForTranscript","electrobunRunTask"]) {
    const value = item.options[field];
    if (value === undefined) continue;
    if (typeof value !== "boolean") throw invalid();
    options[field] = value;
  }
  for (const field of ["allowedDomains","includeChannels","excludeChannels"]) {
    const values = item.options[field];
    if (values === undefined) continue;
    if (!Array.isArray(values)) throw invalid();
    options[field] = values.map(value => label(value));
  }
  if (kind==="mcp" && item.options.naturalLanguage!==undefined) {
    if (item.options.naturalLanguage!==true || service!=="mail" && service!=="slack" || !instructions.trim()) throw invalid();
    if (["conditions","addressedOnly","allowedDomains","slackScope","includeChannels","excludeChannels"].some(key=>Object.hasOwn(item.options,key))) throw invalid();
    options.naturalLanguage=true;
  }
  if (kind==="mcp") {
    const filters=triggerOptions(service==="slack" || service==="mail" ? service : "other",item.options);
    if (filters.conditions?.some(item=>item.field==="sender")) throw invalid();
    Object.assign(options,filters);
  }
  const {slackScope, weeklyAt, weekday, eventAt} = item.options;
  if (kind==="calendar" && item.options.conditions!==undefined) {
    if (!eventAt) throw invalid();
    options.conditions=calendarConditions(item.options.conditions);
  }
  if (slackScope !== undefined) {
    if (!slackScopes.some(value=>value===slackScope)) throw invalid();
    options.slackScope = slackScope;
  }
  const clock = /^(?:[01]\d|2[0-3]):[0-5]\d$/;
  if (kind === "calendar" && weekday !== undefined && weeklyAt === undefined) throw invalid();
  if (weeklyAt !== undefined) {
    if (typeof weeklyAt !== "string" || !clock.test(weeklyAt) || typeof weekday !== "number" || !Number.isInteger(weekday) || weekday < 1 || weekday > 7) throw invalid();
    Object.assign(options, {weeklyAt, weekday});
  }
  if (kind === "mcp" ? !connectors.some(item => item.id === connector && item.kind === "mcp") : connector !== undefined) throw invalid();
  if (kind === "meeting" && !options.meetingStarted && !options.meetingEnded) throw invalid();
  if (options.electrobunRunTask && (kind!=="meeting" || options.waitForTranscript)) throw invalid();
  if (dailyAt !== undefined && (typeof dailyAt !== "string" || !clock.test(dailyAt))) throw invalid();
  if (leadHours !== undefined && (!Number.isFinite(leadHours) || leadHours <= 0 || leadHours >= 168)) throw invalid();
  if (eventAt !== undefined) {
    if (kind !== "calendar" || !calendarEvents.some(value=>value===eventAt && validEventLead(value,leadHours)) || dailyAt !== undefined ||
        weeklyAt !== undefined || eventAt === "invitation" && options.acceptedOnly) throw invalid();
    options.eventAt = eventAt;
  }
  if (kind === "calendar" && !leadHours && !dailyAt && !weeklyAt && !eventAt) throw invalid();
  if (options.includeSeriesSummaries && (kind !== "calendar" || leadHours !== 24 || eventAt || dailyAt || weeklyAt || options.acceptedOnly)) throw invalid();
  return {id:item.id, name:label(item.name), kind, connector, instructions, intervalMinutes, leadHours, dailyAt, service, options};
}

export function decodeDefinition(data: Uint8Array): Definition {
  try {
    if (data.length > 262144) throw invalid();
    const input: Definition = JSON.parse(new TextDecoder("utf-8", {fatal:true}).decode(data));
    const {identity, automation} = input;
    if (input.schemaVersion !== 2 || !Array.isArray(input.skills) || input.skills.length > 64 || new Set(input.skills).size !== input.skills.length) throw invalid();
    const connectors = unique(input.connectors.map(connector));
    const views = validatedViews(input.views.map(item => ({...item, name:{en:item.name.en, ja:item.name.ja ?? item.name.en}})));
    return {schemaVersion:2, id:key(input.id), version:label(input.version,80), tools:toolPolicy(input.tools),
      identity:{name:label(identity.name,80), summary:text(identity.summary), avatar:label(identity.avatar), color:label(identity.color)},
      skills:input.skills.map(key), connectors, views, automation:{sources:unique(automation.sources.map(item => source(item, connectors))),
        schedules:unique(automation.schedules.map(item => ({id:item.id, name:text(item.name), schedule:label(item.schedule), prompt:text(item.prompt,500)})))}};
  } catch { throw invalid(); }
}

export function tryEncodeDefinition(definition: Definition) {
  const data = new TextEncoder().encode(JSON.stringify(definition, null, 2) + "\n");
  return data.length <= 262144 ? data : undefined;
}

export function encodeDefinition(definition: Definition) {
  const data = tryEncodeDefinition(definition);
  if (!data) throw invalid();
  return data;
}
