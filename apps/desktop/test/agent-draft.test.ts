import { afterEach, expect, test } from "bun:test";
import { templates } from "../src/contract/agents";
import { emptyMemory } from "../src/contract/assistant";
import { newAgentDraft } from "../src/ui/agents/agent-draft";
import { setLanguage, translate } from "../src/ui/language";

afterEach(()=>setLanguage("ja"));

test("an empty agent draft is local, paused and has no selected sources",()=>{
  const {agent,schedules}=newAgentDraft();
  expect(agent).toMatchObject({name:"",id:"",revision:0,language:"auto",soul:"",memory:emptyMemory,skills:[],
    remember:false,dreaming:false,paused:true});
  expect(schedules).toEqual([]);
});

test("each template previews the displayed language and makes an independent opt-in draft",()=>{
  for (const locale of ["ja","en"] as const) {
    setLanguage(locale);
    for (const template of templates) {
      const {agent,schedules}=newAgentDraft(template);
      expect(agent).toEqual({id:"",revision:0,name:template.name,avatar:template.avatar,color:template.color,
        language:"auto",soul:translate(template.soul),skills:template.skills,memory:emptyMemory,remember:false,dreaming:false,paused:true});
      expect(schedules).toEqual(template.schedules.map(item=>({...item,prompt:translate(item.prompt)})));
      agent.skills.length=0;
      if (schedules.length) schedules[0].prompt="edited";
      const next=newAgentDraft(template);
      expect(next.agent.skills.length).toBeGreaterThan(0);
      expect(next.agent.language).toBe("auto");
      expect(next.schedules[0]?.prompt).not.toBe("edited");
    }
  }
});
