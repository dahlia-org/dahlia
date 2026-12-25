import { expect, test } from "bun:test";
import { defaultPreferences, type Preferences } from "../src/contract/preferences";
import { autosave, unsaved, type Autosave, type AutosaveEvent } from "../src/ui/settings/autosave";

const loaded = autosave({status:{kind:"idle"}},{type:"received",preferences:defaultPreferences});
const edit = (patch:Partial<Preferences>):AutosaveEvent => ({type:"edit",change:value=>({...value,...patch})});
const run = (state:Autosave,...events:AutosaveEvent[]) => events.reduce(autosave,state);
function sent(state:Autosave) {
  if (state.status.kind!=="saving") throw new Error(`Expected a save, got ${state.status.kind}`);
  return state.status.snapshot;
}

test("an edit waits until it is sent, and a send without changes does nothing", () => {
  expect(run(loaded,{type:"send"}).status).toEqual({kind:"idle"});
  const edited = run(loaded,edit({retentionDays:7}));
  expect(edited.status).toEqual({kind:"pending"});
  expect(sent(run(edited,{type:"send"})).retentionDays).toBe(7);
  expect(run(edited,edit({retentionDays:defaultPreferences.retentionDays})).status).toEqual({kind:"idle"});
});

test("edits made during a save are coalesced into one follow-up save of the latest value", () => {
  const saving = run(loaded,edit({theme:"dark"}),{type:"send"});
  const busy = run(saving,edit({language:"英語"}),{type:"send"},edit({language:"フランス語"}),edit({live:!defaultPreferences.live}),{type:"send"});
  expect(sent(busy)).toEqual(sent(saving));
  const done = run(busy,{type:"saved"});
  expect(done.status).toEqual({kind:"pending"});
  expect(done.draft!.base.theme).toBe("dark");
  expect(done.draft!.base.language).toBe(defaultPreferences.language);
  const next = run(done,{type:"send"});
  expect(sent(next)).toMatchObject({theme:"dark",language:"フランス語",live:!defaultPreferences.live});
  if (next.status.kind!=="saving") throw new Error("not saving");
  expect(next.status.baseline.theme).toBe("dark");
  expect(run(next,{type:"saved"}).status).toEqual({kind:"idle"});
  expect(unsaved(run(next,{type:"saved"}).draft)).toBe(false);
});

test("a failed save reverts only its own unchanged keys and keeps later edits", () => {
  const saving = run(loaded,edit({retentionDays:1,theme:"dark"}),{type:"send"});
  const later = run(saving,edit({theme:"light",textSize:17}));
  const failed = run(later,{type:"failed",error:"設定の変更を取り消しました。"});
  expect(failed.status).toEqual({kind:"failed",error:"設定の変更を取り消しました。"});
  expect(failed.draft!.value).toMatchObject({retentionDays:defaultPreferences.retentionDays,theme:"light",textSize:17});
  expect(failed.draft!.base).toEqual(defaultPreferences);
  const retried = run(failed,{type:"send"});
  expect(sent(retried)).toMatchObject({retentionDays:defaultPreferences.retentionDays,theme:"light",textSize:17});
  expect(run(failed,edit({textSize:defaultPreferences.textSize}),edit({theme:defaultPreferences.theme})).status).toEqual({kind:"idle"});
});

test("an invalid field or an unresolved conflict holds every edit back", () => {
  const blocked = run(loaded,edit({summaryPrompt:"",theme:"dark"}),{type:"send",invalid:"要約の指示：入力してください"});
  expect(blocked.status).toEqual({kind:"pending",invalid:"要約の指示：入力してください"});
  expect(sent(run(blocked,edit({summaryPrompt:"箇条書き"}),{type:"send"}))).toMatchObject({summaryPrompt:"箇条書き",theme:"dark"});

  const other = {...defaultPreferences,theme:"light" as const};
  const conflicted = run(loaded,edit({theme:"dark"}),{type:"received",preferences:other},{type:"send"});
  expect(conflicted.draft!.conflicts).toContain("theme");
  expect(conflicted.status.kind).toBe("pending");
  const kept = run(conflicted,{type:"resolve",keepEdits:true},{type:"send"});
  expect(sent(kept).theme).toBe("dark");
  expect(run(conflicted,{type:"resolve",keepEdits:false}).status).toEqual({kind:"idle"});
});

test("a save lands on top of changes received or applied while it was in flight", () => {
  const saving = run(loaded,edit({theme:"dark"}),{type:"send"});
  const elsewhere = {...defaultPreferences,menuBarEvents:!defaultPreferences.menuBarEvents};
  const done = run(saving,{type:"received",preferences:elsewhere},{type:"applied",change:saved=>({...saved,profile:"自己紹介"})},{type:"saved"});
  expect(done.draft!.base).toEqual({...elsewhere,theme:"dark",profile:"自己紹介"});
  expect(done.draft!.value).toEqual(done.draft!.base);
  expect(done.status).toEqual({kind:"idle"});
});
