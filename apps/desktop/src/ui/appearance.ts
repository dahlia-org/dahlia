import { setLanguage, translate } from "./language-core";
import { defaultAppearance, displayLanguage, type Appearance, type AppearanceRequests } from "../contract/appearance";
import type { RequestClient } from "../contract/request";

const widths = {comfortable:"736px", wide:"1000px", full:"100%"};
let saved: Appearance | undefined;
let preview: Appearance | undefined;
let systemDark: MediaQueryList | undefined;

function applyPalette() {
  const value = preview ?? saved ?? defaultAppearance;
  const dark = value.theme === "system" ? systemDark?.matches : value.theme === "dark";
  document.documentElement.dataset.colorTheme = dark ? value.darkColorTheme : value.lightColorTheme;
}

function displayAppearance(value: Appearance) {
  const root = document.documentElement;
  const language = displayLanguage(value.appLanguage, navigator.languages);
  root.lang = language;
  setLanguage(language);
  root.dataset.theme = value.theme;
  if (!systemDark) {
    systemDark = window.matchMedia("(prefers-color-scheme: dark)");
    systemDark.addEventListener("change", applyPalette);
  }
  applyPalette();
  root.dataset.sidebar = value.sidebarStyle;
  root.style.fontSize = `${value.textSize}px`;
  root.style.setProperty("--main-width",widths[value.mainWidth]);
  root.style.setProperty("--chat-width",widths[value.chatWidth]);
}

export function appearanceChanged(value: Appearance) {
  saved = value;
  if (!preview) displayAppearance(value);
}

export function previewAppearance(value?: Appearance) {
  preview = value;
  displayAppearance(preview ?? saved ?? defaultAppearance);
}

export async function loadAppearance(api: RequestClient<AppearanceRequests>) {
  try {
    const value = await api.appearance({systemLanguage: displayLanguage("system", navigator.languages)});
    if (!saved) appearanceChanged(value);
  } catch { console.warn(translate("外観の設定を読み込めませんでした。")); }
}
