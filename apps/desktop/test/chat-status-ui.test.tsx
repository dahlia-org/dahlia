import { expect, test } from "bun:test";
import { solidDOM } from "./fixtures/solid-dom";

const mount=solidDOM();

test.each(["ja","en"] as const)("ordinary generation retains a hidden status before the first provider event in %s",language=>{
  for (const started of [undefined,1000]) {
    const body=mount(app=>app.mountRunStatus({started}),language);
    expect(body.querySelector(".sr-only[role=status]")?.textContent).toBe(language==="ja" ? "生成中…" : "Generating…");
    expect(!!body.querySelector(".run-time")).toBe(started!==undefined);
  }
});

test.each([{waiting:true},{reviewing:true},{compacting:true},{agentTurn:"notice" as const},{agentTurn:"greeting" as const}])("special run status stays visible: %j",props=>{
  const body=mount(app=>app.mountRunStatus(props));
  expect(body.querySelector("[role=status]")?.classList.contains("sr-only")).toBe(false);
});
