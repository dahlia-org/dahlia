import type { DisplayLanguage } from "./appearance";
import type { AgentAvatar } from "./agent-avatar";
import type { AgentToolPolicy } from "./agent-tools";
import type { Request } from "./request";
import type { ScheduleDraft } from "./tasks";

export type PackageFiles = Map<string, Uint8Array>;
export type BotInput = PackageFiles | {json:Uint8Array};
export const orcaManifest = "dev.orca.bot-sharing/bot.json";
export const botManifests = [orcaManifest, "bot.json"] as const;
/** A part of an imported bot that Dahlia does not carry over, shown in the review. */
export type UnsupportedPart = {
  part: "tool" | "event" | "schedule" | "timezone" | "results" | "memory" | "avatar" | "file" | "field" | "missing";
  name: string;
};
export type AgentPackageReview = AgentAvatar & {
  token: string; name: string; version: string; summary: string;
  files: {path: string; size: number}[]; skills: string[]; commands: string[]; connectors: string[];
  tools: AgentToolPolicy; schedules: ScheduleDraft[]; inactive: string[];
  intake?:{name:string; minutes:number; instructions:string}[];
  unsupported: UnsupportedPart[]; note?: string;
};
export type AgentPackageRequests = {
  reviewAgentPackage: Request<{language: DisplayLanguage; agent?: string; url?: string; requestId?: string}, AgentPackageReview | null>;
  previewAgentFile: Request<{token: string; path: string; offset: number}, {text: string; next?: number} | null>;
  importAgentPackage: Request<{token: string; name: string; selected: number[]}, string>;
  exportAgentPackage: Request<{token: string}, boolean>;
  discardAgentPackage: Request<{token: string} | {requestId: string}>;
};

export function packagePath(path: string) {
  const parts = path.split("/");
  return parts.length <= 16 && new TextEncoder().encode(path).length < 1024 && !/[\\:\p{Cc}\p{Cf}]/u.test(path)
    && parts.every(part => part && !part.startsWith(".") && part !== "node_modules" && part !== "__MACOSX");
}
