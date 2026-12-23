import type { McpSkillName } from "../../contract/mcp-skills";
import guide from "./dahlia-guide/SKILL.md" with { type: "text" };
import recording from "./dahlia-guide/references/recording.md" with { type: "text" };
import summaries from "./dahlia-guide/references/summaries.md" with { type: "text" };
import conversations from "./dahlia-guide/references/conversations.md" with { type: "text" };
import access from "./dahlia-guide/references/access.md" with { type: "text" };
import canvas from "./meeting-canvas/SKILL.md" with { type: "text" };
import diagram from "./meeting-canvas/references/diagram.md" with { type: "text" };
import live from "./meeting-live-follow/SKILL.md" with { type: "text" };
import stream from "./meeting-live-follow/references/stream.md" with { type: "text" };
import review from "./meeting-reviewer/SKILL.md" with { type: "text" };
import search from "./meeting-search/SKILL.md" with { type: "text" };
import examples from "./meeting-search/references/queries.md" with { type: "text" };
import projects from "./projects-optimizer/SKILL.md" with { type: "text" };
import edit from "./summary-editor/SKILL.md" with { type: "text" };
import evidence from "./summary-editor/references/evidence.md" with { type: "text" };

export const guideTopics = { recording, summaries, conversations, access };

export const bundledSkills: Record<McpSkillName, Record<string, string>> = {
  "dahlia-guide": {
    "SKILL.md": guide,
    ...Object.fromEntries(Object.entries(guideTopics).map(([topic, text]) => [`references/${topic}.md`, text])),
  },
  "meeting-canvas": { "SKILL.md": canvas, "references/diagram.md": diagram },
  "meeting-live-follow": { "SKILL.md": live, "references/stream.md": stream },
  "meeting-reviewer": { "SKILL.md": review },
  "meeting-search": { "SKILL.md": search, "references/queries.md": examples },
  "projects-optimizer": { "SKILL.md": projects },
  "summary-editor": { "SKILL.md": edit, "references/evidence.md": evidence },
};
