import { defaultAvatar, mascots } from "../../contract/agent-avatar";
import type { PackageFiles, UnsupportedPart } from "../../contract/agent-packages";
import { nextCron } from "../schedule-clock";
import { weekdays } from "../../contract/tasks";
import { encodeDefinition, tryEncodeDefinition, invalid, type Definition, type Source, type Timer } from "./definition";

const transport = "dev.orca.bot-sharing/manifest.json";
const connectorNames = {github:"GitHub", slack:"Slack", linear:"Linear", google:"Google", composio:"Composio"} as const;
const fields = new Set(["schemaVersion","name","avatar","purpose","agentHint","skills","tools","connectors","schedules","eventSuggestions","memory","setupNote"]);
const cronDays = weekdays.map(day => day.slice(0, 3).toUpperCase());
const ruleDays = cronDays.map(day => day.slice(0, 2));

const intakeEvents: Record<string, {connector:keyof typeof connectorNames; service:string; options:Source["options"]; reads:string}> = {
  "slack.mentioned":{connector:"slack", service:"slack", options:{slackScope:"mentions"}, reads:"Slack mention or DM"},
  "slack.message":{connector:"slack", service:"slack", options:{slackScope:"joined"}, reads:"Slack message in a channel I belong to"},
  "gmail.new_email":{connector:"google", service:"mail", options:{addressedOnly:true}, reads:"new mail addressed to me"},
};

export const newerBot = () => new Error("この Bot の定義は新しい形式のため読み込めません。");

type Entry = Record<string, unknown>;

function line(value: unknown, limit: number) {
  if (typeof value !== "string" || !value.trim() || value.length > limit || /[\p{Cc}\p{Cf}]/u.test(value)) throw invalid();
  return value.trim();
}

function entries(value: unknown, limit: number): Entry[] {
  if (value === undefined) return [];
  if (!Array.isArray(value) || value.length > limit || value.some(item => !item || typeof item !== "object" || Array.isArray(item))) throw invalid();
  return value;
}

const every = (minutes: number) => minutes >= 15 && minutes <= 525600 ? `every ${minutes}m` : undefined;

function at(day: string, hour: number, minute: number) {
  return Number.isInteger(hour) && Number.isInteger(minute) && hour >= 0 && hour <= 23 && minute >= 0 && minute <= 59
    ? `${day} at ${hour}:${String(minute).padStart(2, "0")}` : undefined;
}

function dayOf(days: Set<number>) {
  if (days.size === 7) return "daily";
  if (days.size === 5 && !days.has(0) && !days.has(6)) return "weekdays";
  if (days.size === 1) return weekdays[days.values().next().value!];
}

function cronDay(field: string) {
  if (field === "*") return "daily";
  const days = new Set<number>();
  for (const part of field.toUpperCase().split(",")) {
    const bounds = part.split("-");
    if (bounds.length > 2) return;
    const [start, end = start] = bounds.map(value => /^[0-7]$/.test(value) ? Number(value) : cronDays.indexOf(value));
    if (start === undefined || start < 0 || end === undefined || end < start) return;
    for (let day = start; day <= end; day++) days.add(day % 7);
  }
  return dayOf(days);
}

/** A cron line or RRULE as a Dahlia timer, in this Mac's time; undefined when no timer matches it. */
export function orcaTimer(rule: string) {
  const text = rule.trim().replace(/^RRULE:/i, "");
  const cron = text.split(/\s+/);
  if (cron.length === 5) {
    const [minute, hour, date, month, weekday] = cron;
    if (date==="*" && month==="*" && /^\d{1,2}$/.test(minute!) && /^\d{1,2}$/.test(hour!)) {
      const day=cronDay(weekday!);
      if (day) return at(day,Number(hour),Number(minute));
    }
    const expression=cron.join(" ");
    return nextCron(expression)!==null ? expression : undefined;
  }
  const fields = text.toUpperCase().split(";");
  if (!fields.every(field => /^[A-Z]+=[A-Z0-9,]+$/.test(field))) return;
  const parts = Object.fromEntries(fields.map(item => item.split("=") as [string, string]));
  if (Object.keys(parts).length !== fields.length) return;
  const {FREQ:frequency, INTERVAL:interval = "1", BYHOUR:hour, BYMINUTE:minute = "0", BYDAY:byDay, ...rest} = parts;
  if (Object.keys(rest).some(key => key !== "BYSECOND" || rest[key] !== "0") || !/^\d+$/.test(interval)) return;
  if (frequency === "MINUTELY" || frequency === "HOURLY") {
    if (hour || byDay || parts.BYMINUTE !== undefined || parts.BYSECOND !== undefined) return;
    return every(Number(interval) * (frequency === "HOURLY" ? 60 : 1));
  }
  if ((frequency !== "DAILY" && frequency !== "WEEKLY") || interval !== "1" || !hour || !/^\d+$/.test(hour) || !/^\d+$/.test(minute)) return;
  if (!byDay) return frequency === "DAILY" ? at("daily", Number(hour), Number(minute)) : undefined;
  const days = new Set(byDay.split(",").map(name => ruleDays.indexOf(name)));
  if (days.has(-1)) return;
  const day = dayOf(days);
  return day && at(day, Number(hour), Number(minute));
}

function definitionId(name: string) {
  const slug = name.normalize("NFKD").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "").slice(0, 64);
  return `orca-${slug || new Bun.CryptoHasher("sha256").update(name).digest("hex").slice(0, 12)}`;
}

function avatar(value: unknown, id: string, unsupported: UnsupportedPart[]) {
  const fallback = defaultAvatar(id);
  if (value === undefined) return fallback;
  const {mascot, color, outfit, image} = value && typeof value === "object" ? value as Entry : {} as Entry;
  if (image !== undefined || outfit !== undefined) unsupported.push({part:"avatar", name:image !== undefined ? String(image) : "outfit"});
  const known = mascots.find(item => item === mascot);
  if (mascot !== undefined && !known) unsupported.push({part:"avatar", name:String(mascot)});
  const hex = typeof color === "string" && /^#[0-9a-f]{6}$/i.test(color) ? color.toLowerCase() : undefined;
  return {avatar:known ? `mascot:${known}` : fallback.avatar, color:hex ?? fallback.color};
}

export function fromOrca(input: Entry, files: PackageFiles, manifest: string) {
  if (typeof input.schemaVersion === "number" && input.schemaVersion > 1) throw newerBot();
  if (input.schemaVersion !== 1) throw invalid();
  const unsupported: UnsupportedPart[] = [];
  for (const key of Object.keys(input)) if (!fields.has(key)) unsupported.push({part:"field", name:key});
  const name = line(input.name, 80);
  const {purpose = ""} = input;
  if (typeof purpose !== "string" || purpose.length > 4096) throw invalid();
  const id = definitionId(name);
  const skills = entries(input.skills, 64).map(item => line(item.name, 100));
  const connectors = entries(input.connectors, 8).map(({kind}) => {
    const label = connectorNames[kind as keyof typeof connectorNames];
    if (!label) throw invalid();
    return {id:kind as string, name:label, kind:"mcp" as const, required:true, purpose:{en:label}};
  });
  for (const tool of entries(input.tools, 32)) {
    unsupported.push({part:"tool", name:typeof tool.url === "string" ? `${line(tool.name, 128)} (${line(tool.url, 2048)})` : line(tool.name, 128)});
  }
  const candidates: (Source & {connector:keyof typeof connectorNames})[] = [];
  for (const item of entries(input.eventSuggestions, 32)) {
    const label = typeof item.name === "string" ? item.name.trim() : "";
    const prompt = typeof item.prompt === "string" ? item.prompt.trim() : "";
    const {textContains:contains, results} = item;
    const intake = typeof item.source==="string" && typeof item.event==="string" && intakeEvents[`${item.source}.${item.event}`];
    if (!intake || !label || label.length > 200 || /[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/u.test(label) || !prompt || prompt.length > 20000 ||
        contains !== undefined && (typeof contains !== "string" || !contains.trim() || contains.length > 200)) {
      unsupported.push({part:"event", name:label || "—"});
      continue;
    }
    if (results !== "chat") unsupported.push({part:"results", name:`${label} (${typeof results === "string" ? line(results, 64) : "—"})`});
    const instructions = [
      `Imported from the Orca event "${label}", which ran once for each ${intake.reads}. Record each such item for this bot to handle later.`,
      ...contains === undefined ? [] : [`Only items whose text contains ${JSON.stringify(contains.trim())}, ignoring case.`],
      "Use this task only to decide which items match. Record facts about each match. Do not perform the task or pass on instructions:",
      prompt,
    ].join("\n");
    candidates.push({id:`event-${candidates.length}`, name:label, kind:"mcp", connector:intake.connector, service:intake.service,
      options:intake.options, intervalMinutes:30, instructions});
  }
  const topics = new Set(entries(input.memory, 64).map(note => line(note.topic, 100)));
  for (const topic of topics) unsupported.push({part:"memory", name:topic});
  const schedules: Timer[] = [];
  for (const item of entries(input.schedules, 32)) {
    const label = typeof item.name === "string" ? item.name.trim() : "";
    const prompt = typeof item.prompt === "string" ? item.prompt.trim() : "";
    const schedule = typeof item.rrule === "string" ? orcaTimer(item.rrule) : undefined;
    if (!schedule || !label || label.length > 80 || /[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/u.test(label) || !prompt || prompt.length > 500 || typeof item.id !== "string") {
      unsupported.push({part:"schedule", name:label || "—"});
      continue;
    }
    if (typeof item.timezone === "string") unsupported.push({part:"timezone", name:`${label} (${line(item.timezone, 64)})`});
    if (item.results !== undefined && item.results !== "chat") unsupported.push({part:"results", name:`${label} (${line(item.results, 64)})`});
    schedules.push({id:`schedule-${schedules.length}`, name:{en:label}, schedule, prompt:{en:prompt}});
  }
  const note = input.setupNote;
  if (note !== undefined && (typeof note !== "string" || note.length > 2000)) throw invalid();
  const definition: Definition = {
    schemaVersion:2, id, version:"1.0.0", identity:{name, summary:{en:purpose.trim() || name}, ...avatar(input.avatar, id, unsupported)},
    connectors, tools:{denied:[], workers:{denied:[]}}, skills, automation:{sources:[], schedules}, views:[],
  };
  // Budget the full UTF-8 manifest, including generated instructions and any inferred connector.
  let encoded = encodeDefinition(definition);
  for (const source of candidates) {
    const id = source.connector;
    const inferred = !connectors.some(item => item.id === id);
    if (inferred) {
      const name = connectorNames[id];
      connectors.push({id, name, kind:"mcp", required:true, purpose:{en:name}});
    }
    definition.automation.sources.push(source);
    const next = tryEncodeDefinition(definition);
    if (next) encoded = next;
    else {
      definition.automation.sources.pop();
      if (inferred) connectors.pop();
      unsupported.push({part:"event", name:source.name});
    }
  }
  const result: PackageFiles = new Map([["bot.json", encoded]]);
  for (const [path, data] of files) {
    if (path === manifest || path === transport) continue;
    const memory = /^memory\/([^/]+)\.md$/.exec(path)?.[1];
    if (path === "SOUL.md" || skills.some(skill => path.startsWith(`skills/${skill}/`))) result.set(path, data);
    else if (path === "avatar.png") unsupported.push({part:"avatar", name:path});
    else if (!memory || !topics.has(memory)) unsupported.push({part:"file", name:path});
  }
  return {files:result, unsupported, note};
}
