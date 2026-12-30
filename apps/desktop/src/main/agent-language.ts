import { outputLanguages } from "../contract/agent-language";
import type { DisplayLanguage } from "../contract/appearance";

export function agentLanguageRule(display:DisplayLanguage,continuing=false) {
  const fallback=continuing
    ? `Match the language of the current conversation, using ${outputLanguages[display]} if unclear.`
    : `Start this conversation in ${outputLanguages[display]}.`;
  return `Response language: Honor the user's explicit request, then any language preference in the supplied memory. Otherwise: ${fallback}`;
}
