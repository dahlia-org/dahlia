import { afterEach, expect, test } from "bun:test";
import { renderToStaticMarkup } from "react-dom/server";
import { defaultAppearance, defaultMenuBar } from "../src/contract/appearance";
import { AppearanceSettings } from "../src/ui/settings/AppearanceSettings";
import { setLanguage } from "../src/ui/language";

afterEach(()=>setLanguage("ja"));

test.each([["ja","配色","カラーテーマ"],["en","Color scheme","Color theme"]] as const)("color schemes and color themes are separate radio groups in %s",(language,scheme,theme)=>{
  setLanguage(language);
  const markup=renderToStaticMarkup(<AppearanceSettings settings={{...defaultAppearance,...defaultMenuBar,theme:"dark",lightColorTheme:"ocean",darkColorTheme:"rose",calendar:false}}
    update={()=>{}} disabled={false}/>);
  expect(markup).toContain(`aria-label="${scheme}"`);
  expect(markup).toContain(`>${theme}</h3>`);
  for (const [name,selected] of [["theme","dark"],["lightColorTheme","ocean"],["darkColorTheme","rose"]]) {
    const radios=markup.match(new RegExp(`<input type="radio"[^>]*name="${name}"[^>]*>`, "g")) ?? [];
    expect(radios).toHaveLength(name==="theme" ? 3 : 6);
    expect(radios.filter(r=>r.includes('checked=""'))).toEqual([expect.stringContaining(`value="${selected}"`)]);
  }
  expect(markup.match(/class="window-preview" data-scheme="light" data-color-theme="ocean"/g)).toHaveLength(2);
  expect(markup.match(/class="window-preview" data-scheme="dark" data-color-theme="rose"/g)).toHaveLength(2);
});
