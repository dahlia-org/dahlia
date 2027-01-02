import { expect, test } from "bun:test";
import { summaryDraftBody } from "../src/ui/summary/summary-draft";

test("legacy summary recovery preserves editable text and falls back to the complete raw record",()=>{
  expect(summaryDraftBody(JSON.stringify({base:"old",body:"  unsaved\nsummary  "}))).toBe("  unsaved\nsummary  ");
  expect(summaryDraftBody(JSON.stringify({base:null,body:""}))).toBe("");
  for (const raw of ["{broken", "null", "42", '{"body":123}', '{"other":"retained"}']) {
    expect(summaryDraftBody(raw)).toBe(raw);
  }
});
