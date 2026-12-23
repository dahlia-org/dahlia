import type { DisplayLanguage } from "./appearance";

export const automaticLanguage="auto";
export const outputLanguages={ja:"日本語",en:"English",zh:"中文",ko:"한국어",fr:"Français",de:"Deutsch",es:"Español"};
export const agentLanguageCodes={japanese:"ja",english:"en",chinese:"zh",korean:"ko",french:"fr",german:"de",spanish:"es"} as const;
export const agentLanguages:Record<string,string>={
  "":automaticLanguage,
  ...Object.fromEntries(Object.entries(agentLanguageCodes).map(([key,code])=>[key,outputLanguages[code]])),
};

export function initialReplyLanguage(language:string,display:DisplayLanguage) {
  return language===automaticLanguage ? outputLanguages[display] : language;
}
