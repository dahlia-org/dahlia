import { afterEach, expect, test } from "bun:test";
import { Children, isValidElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { RunStatus } from "../src/ui/chat/RunStatus";
import { setLanguage, translate } from "../src/ui/language";

afterEach(()=>setLanguage("ja"));

test.each(["ja","en"] as const)("ordinary generation retains a hidden status before the first provider event in %s",language=>{
  setLanguage(language);
  const markup=renderToStaticMarkup(<RunStatus/>);
  expect(markup).toContain('role="status"');
  expect(markup).toContain('class="sr-only"');
  expect(markup).toContain(translate("生成中…"));
  const timed=RunStatus({started:1000});
  const children=Children.toArray(timed!.props.children);
  expect(children.some(child=>isValidElement<{role?:string;className?:string}>(child) && child.props.role==="status" && child.props.className==="sr-only")).toBe(true);
  expect(children.some(child=>isValidElement<{className?:string}>(child) && child.props.className==="run-time")).toBe(true);
});

test.each([{waiting:true},{reviewing:true},{compacting:true},{agentTurn:"notice" as const},{agentTurn:"greeting" as const}])("special run status stays visible: %j",props=>{
  const markup=renderToStaticMarkup(<RunStatus {...props}/>);
  expect(markup).toContain('role="status"');
  expect(markup).not.toContain('class="sr-only"');
});
