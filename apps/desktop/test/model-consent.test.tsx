import { expect, test } from "bun:test";
import { solidDOM } from "./fixtures/solid-dom";

const mount=solidDOM();

test("settings approval shows both Unity routes and requires a known proposed model",()=>{
  const current={provider:"Pi",model:"unity-old",workspace:"first.cloud.databricks.com",service:"system.ai.a"};
  const next={...current,model:"unity-next",workspace:"second.cloud.databricks.com"};
  for (const catalog of [[current],[current,next]]) {
    const panel=mount(app=>app.mountToolConfirmation({catalog,disabled:false,decide:async()=>true,request:{kind:"settings",id:"review",changes:[{id:"summary.model",label:{ja:"モデル",en:"Model"},
        applies:"generation",before:"Pi/unity-old",after:"Pi/unity-next"}]}}));
    const text=panel.textContent;
    expect(text).toContain(current.workspace);
    expect(text).not.toContain("Pi/unity-");
    expect(text.includes(next.workspace)).toBe(catalog.length===2);
    expect(panel.querySelector("button.primary")?.hasAttribute("disabled")).toBe(catalog.length===1);
  }
});

test("a proposed Unity task cannot be accepted until its workspace is shown",()=>{
  const destination={provider:"Pi",model:`unity-${crypto.randomUUID()}`};
  const model={...destination,workspace:"demo.cloud.databricks.com",service:"system.ai.gpt-test",hidden:true};
  for (const catalog of [undefined,[],[model]]) {
    const panel=mount(app=>app.mountToolConfirmation({catalog,disabled:false,decide:async()=>true,request:{kind:"workers",action:"launch",agent:"Agent",id:"review",paused:false,
        suggested:true,message:"Review",destination}}));
    const text=panel.textContent;
    expect(text).not.toContain(destination.model);
    expect(text.includes(model.workspace)).toBe(!!catalog?.length);
    expect(panel.querySelector("button.primary")?.hasAttribute("disabled")).toBe(!catalog?.length);
  }
});

test("schedule approval names the conversation and resolves the Bot model",()=>{
  const choice={provider:"Pi",model:"unity-test"};
  const model={...choice,workspace:"team.cloud.databricks.com",service:"system.ai.model"};
  for (const catalog of [[],[model]]) {
    const panel=mount(app=>app.mountToolConfirmation({catalog,disabled:false,decide:async()=>true,request:{kind:"schedule",action:"create",agent:"Agent",id:"review",paused:false,
        automatic:choice,draft:{trigger:"daily",minutes:540,prompt:"Check"}}}));
    const text=panel.textContent;
    expect(text).toContain("ホームチャット");
    expect(text).not.toContain(choice.model);
    expect(text.includes(model.workspace)).toBe(!!catalog.length);
    expect(panel.querySelector("button.primary")?.hasAttribute("disabled")).toBe(!catalog.length);
  }
});
