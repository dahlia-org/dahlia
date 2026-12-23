import type { McpAccess } from "./mcp-registration";

const reading = ["dahlia-guide", "meeting-live-follow", "meeting-reviewer", "meeting-search", "projects-optimizer"] as const;
const editing = [...reading, "meeting-canvas", "summary-editor"] as const;
export type McpSkillName = typeof editing[number];

export function allowsMcpWrites(access: McpAccess) {
  return access === "write" || access === "organize";
}

export function mcpSkillNames(access: McpAccess): readonly McpSkillName[] {
  if (access === "off") return [];
  return allowsMcpWrites(access) ? editing : reading;
}
