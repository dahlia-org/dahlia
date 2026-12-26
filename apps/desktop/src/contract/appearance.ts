import type { Request } from "./request";

export const readingWidths = {comfortable: "読みやすい幅", wide: "広め", full: "ウィンドウいっぱい"} as const;
export const colorThemes = {dahlia: "Dahlia", rose: "Rose", grove: "Grove", ocean: "Ocean", ember: "Ember", iris: "Iris"} as const;
export type ColorTheme = keyof typeof colorThemes;
export type DisplayLanguage = "ja" | "en";
export const defaultMenuBar = {menuBarEvents: false, menuBarTitle: true, menuBarCountdown: true};
export type MenuBarPreferences = typeof defaultMenuBar;
export type Appearance = {
  appLanguage: "system" | DisplayLanguage;
  theme: "system" | "light" | "dark";
  lightColorTheme: ColorTheme;
  darkColorTheme: ColorTheme;
  textSize: number;
  mainWidth: keyof typeof readingWidths;
  chatWidth: keyof typeof readingWidths;
  sidebarStyle: "standard" | "compact";
};
export const defaultAppearance: Appearance = {
  appLanguage:"system", theme:"system", lightColorTheme:"dahlia", darkColorTheme:"dahlia",
  textSize:14, mainWidth:"wide", chatWidth:"comfortable", sidebarStyle:"standard",
};

export type AppearanceRequests = {appearance: Request<{systemLanguage: DisplayLanguage}, Appearance>};
export type AppearanceMessages = {appearanceChanged: Appearance};

export function displayLanguage(choice: Appearance["appLanguage"], preferred: readonly string[]): DisplayLanguage {
  if (choice !== "system") return choice;
  for (const locale of preferred) {
    const language = locale.toLowerCase().split(/[-_]/)[0];
    if (language === "ja" || language === "en") return language;
  }
  return "en";
}

export function appearanceOf({appLanguage, theme, lightColorTheme, darkColorTheme, textSize, mainWidth, chatWidth, sidebarStyle}: Appearance): Appearance {
  if (!["system","ja","en"].includes(appLanguage) || !["system","light","dark"].includes(theme) ||
      !Object.hasOwn(colorThemes,lightColorTheme) || !Object.hasOwn(colorThemes,darkColorTheme) ||
      !Number.isInteger(textSize) || textSize < 12 || textSize > 18 ||
      !Object.hasOwn(readingWidths,mainWidth) || !Object.hasOwn(readingWidths,chatWidth) || !["standard","compact"].includes(sidebarStyle)) {
    throw new Error("外観の設定を確認してください。");
  }
  return {appLanguage, theme, lightColorTheme, darkColorTheme, textSize, mainWidth, chatWidth, sidebarStyle};
}
