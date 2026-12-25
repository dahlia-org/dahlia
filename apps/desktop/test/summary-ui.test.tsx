import { expect, test } from "bun:test";
import { renderToStaticMarkup } from "react-dom/server";
import { SummaryRegenerate } from "../src/ui/summary/SummaryRegenerate";
import { summaryDraftBody } from "../src/ui/summary/SummaryDraftRecovery";

test("legacy summary recovery preserves editable text and falls back to the complete raw record",()=>{
  expect(summaryDraftBody(JSON.stringify({base:"old",body:"  unsaved\nsummary  "}))).toBe("  unsaved\nsummary  ");
  expect(summaryDraftBody(JSON.stringify({base:null,body:""}))).toBe("");
  for (const raw of ["{broken", "null", "42", '{"body":123}', '{"other":"retained"}']) {
    expect(summaryDraftBody(raw)).toBe(raw);
  }
});

test.each([false,true])("regeneration submission and model selection share the busy guard: %s",disabled=>{
  const dialog=SummaryRegenerate({api:{models:async()=>[]},changes:new EventTarget(),
    generation:{summaryConfigured:true,summaryStyle:"standard",chatConfigured:true,summaryImages:false},
    draft:{prompt:"keep these instructions",style:""},change:()=>{},close:()=>{},submit:async()=>{},disabled});
  expect(dialog.props.disabled).toBe(disabled);
  const markup=renderToStaticMarkup(dialog);
  expect(markup).toContain("keep these instructions");
  const submit=markup.match(/<button[^>]*class="primary"[^>]*>/)![0];
  const picker=markup.match(/<button[^>]*class="quiet chat-model"[^>]*>/)![0];
  expect(submit.includes('disabled=""')).toBe(disabled);
  expect(picker.includes('disabled=""')).toBe(disabled);
  expect(markup).toContain("キャンセル");
});
