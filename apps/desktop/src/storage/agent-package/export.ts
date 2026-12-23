import { skills } from "../../contract/agents";
import { avatarFor } from "../../contract/agent-avatar";
import type { PackageFiles } from "../../contract/agent-packages";
import type { AssistantStore } from "../assistant";
import { agentToolPolicy } from "../worker-tools";
import { parsePackage } from "./contents";
import { encodeDefinition, type Definition } from "./definition";
import { portableIntake } from "./portable-intake";
import { portableSchedules } from "./schedule";

export function exportPlan(assistant: AssistantStore, id: string) {
  const {agent, home, schedules, installed, intake, intakeChanged} = assistant.packageSource(id);
  const {views, revision} = home.config();
  const paths = new Set(installed?.assets);
  for (const view of views) if (view.path.startsWith("views/")) paths.add(view.path);
  const original = installed?.definition;
  const {connectors,sources}=portableIntake(original?.connectors ?? [],installed?.retained ?? [],intake);
  const summary = original?.identity.summary ?? {en:agent.name};
  const definition: Definition = {
    schemaVersion:2, id:original?.id ?? `agent-${agent.id}`, version:original?.version ?? "1.0.0",
    identity:{...avatarFor(agent), summary, name:agent.name}, views, skills:original?.skills.slice() ?? [],
    tools:agentToolPolicy(agent), connectors,
    automation:portableSchedules(schedules,sources),
  };
  const encoder = new TextEncoder();
  const files: PackageFiles = new Map([["SOUL.md", encoder.encode(agent.soul)]]);
  for (const skill of agent.skills) {
    const name = skill.replace(/^user:/, "");
    if (definition.skills.includes(name)) throw new Error("同名の同梱スキルがあります。選択を解除してください。");
    definition.skills.push(name);
    const description = skill.startsWith("user:") ? assistant.skills.version(name).description : skills[name as keyof typeof skills].name;
    const body = `---\nname: ${name}\ndescription: ${JSON.stringify(description)}\n---\n\n${assistant.skills.instructions([skill])}\n`;
    files.set(`skills/${name}/SKILL.md`, encoder.encode(body));
  }
  files.set("agent.json", encodeDefinition(definition));
  function finish(assets: PackageFiles) {
    if (assistant.agent(id).revision !== agent.revision || home.config().revision !== revision || intakeChanged()) {
      throw new Error("Agent の設定が変更されました。開き直してください。");
    }
    return parsePackage(new Map([...files, ...assets]));
  }
  return {root:home.path, paths:[...paths], finish};
}
