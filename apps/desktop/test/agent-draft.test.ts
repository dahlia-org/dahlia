import { afterEach, expect, test } from "bun:test";
import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { ChatMarkdown } from "../lib/screens/ChatMarkdown";
import { templates } from "../src/contract/agents";
import { emptyMemory } from "../src/contract/assistant";
import { initialSoul, newAgentDraft } from "../src/ui/agents/agent-draft";
import { setLanguage, translate } from "../src/ui/language";

afterEach(()=>setLanguage("ja"));

test("the SOUL preview displays the literal Bot name in its heading",()=>{
  for (const draft of [newAgentDraft(),newAgentDraft(templates[0])]) {
    for (const name of ["Support <EU>","**Ops** [team](url) #","R&amp;D \\_test_"]) {
      const content=initialSoul(draft,name,draft.description || "Help");
      expect(renderToStaticMarkup(createElement(ChatMarkdown,{content})))
        .toContain(renderToStaticMarkup(createElement("h1",null,name)));
    }
  }
});

test("an empty agent draft is local, paused and has no selected sources",()=>{
  const draft=newAgentDraft();
  expect(draft.agent).toMatchObject({name:"",id:"",revision:0,memory:emptyMemory,skills:[],dreaming:false,paused:true});
  expect(draft.agent).not.toHaveProperty("soul");
  expect(draft.description).toBe("");
  expect(draft.schedules).toEqual([]);
});

test("each template previews the displayed language and makes an independent opt-in draft",()=>{
  for (const locale of ["ja","en"] as const) {
    setLanguage(locale);
    for (const template of templates) {
      const {agent,description,schedules}=newAgentDraft(template);
      expect(agent).toEqual({id:"",revision:0,name:template.name,avatar:template.avatar,color:template.color,
        skills:template.skills,memory:emptyMemory,dreaming:false,paused:true});
      expect(description).toBe(translate(template.instructions));
      expect(schedules).toEqual(template.schedules.map(item=>({...item,prompt:translate(item.prompt)})));
      agent.skills.length=0;
      if (schedules.length) schedules[0].prompt="edited";
      const next=newAgentDraft(template);
      expect(next.agent.skills.length).toBeGreaterThan(0);
      expect(next.agent).not.toHaveProperty("language");
      expect(next.schedules[0]?.prompt).not.toBe("edited");
    }
  }
});

test("a template keeps its work instructions and language when only the name or spacing changes",()=>{
  for (const locale of ["ja","en"] as const) {
    setLanguage(locale);
    for (const template of templates) {
      const draft=newAgentDraft(template);
      const purpose=translate(template.purpose);
      const soul=initialSoul(draft,"  記録係 ",` ${draft.description.replaceAll(" ","  \n")} `);
      expect(soul).toStartWith(`# 記録係\n\n${purpose}\n\n## ${locale==="ja" ? "仕事の進め方" : "How I work"}\n\n`);
      expect(soul).toContain(translate(template.instructions));
      expect(soul).toContain(template.name);
      expect(soul).toContain(locale==="ja" ? "## 禁止事項\n\n- ユーザーの承認なしに" : "## Never\n\n- Do not send");
      for (const item of draft.schedules) expect(soul).not.toContain(item.prompt);
    }
  }
});

test("editing a purpose drops the old instructions but keeps the source and limits in the draft language",()=>{
  const draft=newAgentDraft(templates[1]);
  setLanguage("en");
  const soul=initialSoul(draft,"記録係"," 会議の宿題を整理\n  結果を報告 ");
  expect(soul).toStartWith("# 記録係\n\n会議の宿題を整理 結果を報告\n\n## 仕事の進め方\n\n- テンプレート「Meeting Follow-up」");
  expect(soul).not.toContain("フォローアップ文案");
  expect(soul).toContain("## 禁止事項");
});

test("a blank description uses the template purpose only when a template was selected",()=>{
  const blank=newAgentDraft();
  expect(initialSoul(blank,"記録係","宿題を整理")).toStartWith("# 記録係\n\n宿題を整理\n\n## 禁止事項");
  expect(initialSoul(blank,"記録係"," \n ")).toBe("");
  const cleared=initialSoul(newAgentDraft(templates[1]),"記録係","\t");
  expect(cleared).toStartWith("# 記録係\n\n決定事項と次の行動をまとめて文案を作成\n");
  expect(cleared).not.toContain("フォローアップ文案");
});
