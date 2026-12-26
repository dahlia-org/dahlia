import type { Database } from "bun:sqlite";
import type { DisplayLanguage } from "../../contract/appearance";
import { avatarFor } from "../../contract/agent-avatar";
import { automaticLanguage } from "../../contract/agent-language";
import { emptyMemory, type Agent } from "../../contract/assistant";
import { insertSchedule } from "../schedules";
import type { ParsedPackage } from "./contents";
import { decodeDefinition, invalid } from "./definition";
import { packageSchedules } from "./schedule";

export type PackageInstall = {contents:ParsedPackage; language:DisplayLanguage; name:string; selected:number[]};

export function installDefinition(db: Database, input: PackageInstall, create: (agent: Agent) => string) {
  const {contents, language, name, selected} = input;
  const {definition, assets, skills, soul} = contents;
  const {schedules,retained} = packageSchedules(definition, language);
  if (!Array.isArray(selected) || new Set(selected).size !== selected.length ||
      selected.some(index => !Number.isSafeInteger(index) || !schedules[index]) ||
      typeof name !== "string" || !name.trim() || name.length > 80 || /[\p{Cc}\p{Cf}]/u.test(name)) throw invalid();
  const agent = create({id:"", name, soul, ...avatarFor({id:definition.id,...definition.identity}), language:automaticLanguage, skills:[],
    memory:emptyMemory, paused:true,  dreaming:false, revision:0});
  const manifest = {...definition,automation:{sources:retained,schedules:[]}};
  db.run<[string,string,string,string]>("INSERT INTO agent_packages(agent,definition,assets,instructions) VALUES (?,?,?,?)",
    [agent, JSON.stringify(manifest), JSON.stringify(assets), skills]);
  const now = Date.now();
  for (const index of selected) insertSchedule(db, {...schedules[index], agent}, now);
  return agent;
}

export function installedDefinition(db: Database, agent: string) {
  const row = db.query<{definition:string; assets:string}, [string]>("SELECT definition,assets FROM agent_packages WHERE agent=?").get(agent);
  if (!row) return;
  const definition = decodeDefinition(new TextEncoder().encode(row.definition));
  const assets:unknown = JSON.parse(row.assets);
  if (!Array.isArray(assets) || assets.some(path => typeof path !== "string" || !/^(views|skills)\//.test(path)
    || path.includes("\\") || path.includes("\0") || path.split("/").some(part=>!part || part===".." || part==="."))) throw invalid();
  const retained = definition.automation.sources.filter(source=>source.kind === "calendar"
    ? source.leadHours!==24 || !!source.dailyAt || !!source.options.weeklyAt || !!source.options.acceptedOnly
    : source.kind === "mcp" || source.options.meetingEnded && !source.options.waitForTranscript);
  return {definition, assets,retained};
}
