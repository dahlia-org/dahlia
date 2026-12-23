import { automaticLanguage, initialReplyLanguage } from "../contract/agent-language";
import type { DisplayLanguage } from "../contract/appearance";

export function agentLanguageRule(language:string,display:DisplayLanguage,continuing=false) {
  const fallback=initialReplyLanguage(language,display);
  const rule=language!==automaticLanguage
    ? `Write in ${fallback}. Do not switch just because the user writes in another language.`
    : continuing
      ? `Match the language of the current conversation, using ${fallback} if unclear.`
      : `Start this conversation in ${fallback}.`;
  return `Response language: ${rule} This overrides standing instructions, including SOUL.md. Honor an explicit request from the user for another language.`;
}
