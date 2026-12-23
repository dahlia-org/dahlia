import type { ToolAccess } from "../contract/provider";
import { guideTopics } from "./bundled-skills/catalog";
import { text, tool, validCall } from "./tool-input";

const definitions = [tool("dahlia_guide",
  "Read the bundled Dahlia Bun user guide to explain recording and recovery, summaries and screenshot selection, conversations and Agents, or access and backups. This is static help, not the user's current settings.",
  {topic: {...text, enum: Object.keys(guideTopics)}})];

export const guideTool: ToolAccess = {
  definitions,
  execute(name, args) {
    if (!validCall(definitions, name, args) || typeof args.topic !== "string" || !Object.hasOwn(guideTopics, args.topic)) {
      throw new Error("Unknown guide topic");
    }
    return guideTopics[args.topic as keyof typeof guideTopics];
  },
};
