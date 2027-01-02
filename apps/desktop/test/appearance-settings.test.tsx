import { expect, test } from "bun:test";
import type { HTMLInputElement } from "happy-dom";
import { defaultAppearance, defaultMenuBar } from "../src/contract/appearance";
import { solidDOM } from "./fixtures/solid-dom";

const mount=solidDOM();

test.each([["ja","配色","カラーテーマ"],["en","Color scheme","Color theme"]] as const)("color schemes and color themes are separate radio groups in %s",(language,scheme,theme)=>{
  const body=mount(app=>app.mountAppearanceSettings({settings:{...defaultAppearance,...defaultMenuBar,theme:"dark",lightColorTheme:"ocean",darkColorTheme:"rose",calendar:false},
    update:()=>{},disabled:false}),language);
  expect(body.querySelector('[role="radiogroup"]')?.getAttribute("aria-label")).toBe(scheme);
  expect(Array.from(body.querySelectorAll("h3"),heading=>heading.textContent)).toContain(theme);
  for (const [name,selected] of [["theme","dark"],["lightColorTheme","ocean"],["darkColorTheme","rose"]]) {
    const radios=body.querySelectorAll<HTMLInputElement>(`input[type=radio][name="${name}"]`);
    expect(radios).toHaveLength(name==="theme" ? 3 : 6);
    expect(Array.from(radios).filter(input=>input.checked).map(input=>input.value)).toEqual([selected]);
  }
  expect(body.querySelectorAll('.window-preview[data-scheme="light"][data-color-theme="ocean"]')).toHaveLength(2);
  expect(body.querySelectorAll('.window-preview[data-scheme="dark"][data-color-theme="rose"]')).toHaveLength(2);
});
