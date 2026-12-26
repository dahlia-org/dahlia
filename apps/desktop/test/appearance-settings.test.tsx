import { afterEach, expect, test } from "bun:test";
import { renderToStaticMarkup } from "react-dom/server";
import { defaultAppearance, defaultMenuBar } from "../src/contract/appearance";
import { AppearanceSettings } from "../src/ui/settings/AppearanceSettings";
import { setLanguage } from "../src/ui/language";

afterEach(()=>setLanguage("ja"));

test.each([["ja","配色","カラーテーマ"],["en","Color scheme","Color theme"]] as const)("color schemes and color themes are separate radio groups in %s",(language,scheme,theme)=>{
  setLanguage(language);
  const markup=renderToStaticMarkup(<AppearanceSettings settings={{...defaultAppearance,...defaultMenuBar,theme:"dark",colorTheme:"ocean",calendar:false}}
    update={()=>{}} disabled={false}/>);
  const group=(label:string)=>markup.split(`role="radiogroup" aria-label="${label}">`)[1]!.split("</div>")[0]!;
  const radios=(label:string)=>[...group(label).matchAll(/<input type="radio"[^>]*?( checked="")? value="(\w+)"/g)];
  expect(radios(scheme).map(([,,value])=>value)).toEqual(["system","light","dark"]);
  expect(radios(theme).map(([,,value])=>value)).toEqual(["dahlia","rose","grove","ocean","ember","iris"]);
  expect(radios(scheme).filter(([,checked])=>checked).map(([,,value])=>value)).toEqual(["dark"]);
  expect(radios(theme).filter(([,checked])=>checked).map(([,,value])=>value)).toEqual(["ocean"]);
  expect([...group(theme).matchAll(/>(\w+)<\/span><\/label>/g)].map(([,name])=>name)).toEqual(["Dahlia","Rose","Grove","Ocean","Ember","Iris"]);
  expect(group(scheme).match(/class="window-preview"/g)).toHaveLength(4);
  expect(group(theme).match(/data-color-theme="rose"/g)).toHaveLength(2);
});
