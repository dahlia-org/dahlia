import { expect, test } from "bun:test";
import { renderToStaticMarkup } from "react-dom/server";
import { ToolConfirmation } from "../src/ui/ToolConfirmation";
import { ModelCatalog } from "../src/ui/model-catalog";

test("settings approval shows both Unity routes and requires a known proposed model",()=>{
  const current={provider:"Pi",model:"unity-old",workspace:"first.cloud.databricks.com",service:"system.ai.a"};
  const next={...current,model:"unity-next",workspace:"second.cloud.databricks.com"};
  for (const catalog of [[current],[current,next]]) {
    const markup=renderToStaticMarkup(<ModelCatalog.Provider value={{catalog,error:"",retry:()=>{}}}>
      <ToolConfirmation request={{kind:"settings",id:"review",changes:[{id:"summary.model",label:{ja:"モデル",en:"Model"},
        applies:"generation",before:"Pi/unity-old",after:"Pi/unity-next"}]}} decide={async()=>true}/>
    </ModelCatalog.Provider>);
    expect(markup).toContain(current.workspace);
    expect(markup).not.toContain("Pi/unity-");
    expect(markup.includes(next.workspace)).toBe(catalog.length===2);
    expect(markup.match(/<button[^>]*class="primary"[^>]*>/)![0].includes("disabled")).toBe(catalog.length===1);
  }
});

test("a proposed Unity task cannot be accepted until its workspace is shown",()=>{
  const destination={provider:"Pi",model:`unity-${crypto.randomUUID()}`};
  const model={...destination,workspace:"demo.cloud.databricks.com",service:"system.ai.gpt-test",hidden:true};
  for (const catalog of [undefined,[],[model]]) {
    const markup=renderToStaticMarkup(<ModelCatalog.Provider value={{catalog,error:"",retry:()=>{}}}>
      <ToolConfirmation request={{kind:"workers",action:"launch",agent:"Agent",id:"review",paused:false,
        suggested:true,message:"Review",destination}} decide={async()=>true}/>
    </ModelCatalog.Provider>);
    expect(markup).not.toContain(destination.model);
    expect(markup.includes(model.workspace)).toBe(!!catalog?.length);
    expect(markup.match(/<button[^>]*class="primary"[^>]*>/)![0].includes("disabled")).toBe(!catalog?.length);
  }
});

test("schedule approval names the conversation and resolves default and override destinations",()=>{
  const choice={provider:"Pi",model:"unity-test"};
  const model={...choice,workspace:"team.cloud.databricks.com",service:"system.ai.model"};
  const threads=[{id:"opaque-id",title:"Customer planning\u202e"}];
  const route={runsIn:{thread:"opaque-id"},resultsTo:"inbox"} as const;
  for (const override of [false,true]) for (const catalog of [[],[model]]) {
    const markup=renderToStaticMarkup(<ModelCatalog.Provider value={{catalog,error:"",retry:()=>{}}}>
      <ToolConfirmation threads={threads} request={{kind:"schedule",action:"create",agent:"Agent",id:"review",paused:false,
        automatic:override ? undefined : choice,draft:{route,trigger:"daily",minutes:540,prompt:"Check",destination:override ? choice : undefined}}}
        decide={async()=>true}/>
    </ModelCatalog.Provider>);
    expect(markup).toContain("Customer planning\\u202e");
    expect(markup).not.toContain("\u202e");
    expect(markup).not.toContain("opaque-id");
    expect(markup).not.toContain(choice.model);
    expect(markup.includes(model.workspace)).toBe(!!catalog.length);
    expect(markup.match(/<button[^>]*class="primary"[^>]*>/)![0].includes("disabled")).toBe(!catalog.length);
  }
});
