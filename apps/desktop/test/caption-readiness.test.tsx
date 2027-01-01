import { expect, test } from "bun:test";
import { renderToStaticMarkup } from "react-dom/server";
import { CaptionReadiness } from "../src/ui/settings/CaptionReadiness";
import { language } from "../src/ui/language";

test("caption readiness distinguishes simplified and traditional Chinese",()=>{
  const names = new Intl.DisplayNames(language(),{type:"language"});
  for (const [locale,script] of [["zh-CN","zh-Hans"],["zh-TW","zh-Hant"]] as const) {
    const markup = renderToStaticMarkup(<CaptionReadiness locale={locale} refresh={()=>{}} inspect={async()=>({speech:"installed"})}/>);
    expect(markup).toContain(names.of(script)!);
  }
});
