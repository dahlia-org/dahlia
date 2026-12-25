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

test("an early save notification preserves later edits, including a return to the original value",()=>{
  const saving=run(loaded,edit({theme:"dark"}),{type:"send"});
  for (const theme of ["light",defaultPreferences.theme] as const) {
    const next=run(saving,edit({theme}),{type:"received",preferences:{...sent(saving),textSize:17}},{type:"saved"},{type:"send"});
    expect(sent(next)).toMatchObject({theme,textSize:17});
  }
  const external=run(saving,{type:"received",preferences:{...defaultPreferences,theme:"light"}});
  expect(external.draft!.conflicts).toContain("theme");
});

test("failed saves never combine an earlier provider with a later model",()=>{
  const saving=run(loaded,edit({taskProvider:"B",taskModel:"y"}),{type:"send"});
  const failed=run(saving,edit({taskModel:"z"}),{type:"failed",error:"offline"});
  expect(sent(run(failed,{type:"send"}))).toMatchObject({taskProvider:"B",taskModel:"z"});
});

test("a peer change during a save remains resolvable after rejection or acknowledgement",()=>{
  const saving=run(loaded,edit({taskProvider:"B",taskModel:"y"}),{type:"send"});
  const peer={...defaultPreferences,taskProvider:"B",taskModel:"peer"};
  for (const result of [{type:"failed",error:"stale"},{type:"saved"}] as const) {
    const received=run(saving,{type:"received",preferences:peer});
    expect(run(received,{type:"resolve",keepEdits:true})).toBe(received);
    const conflict=run(received,result);
    expect(conflict.draft!.conflicts).toContain("taskModel");
    expect(run(conflict,{type:"resolve",keepEdits:false}).draft!.value).toEqual(peer);
    expect(sent(run(conflict,{type:"resolve",keepEdits:true},{type:"send"}))).toMatchObject({taskProvider:"B",taskModel:"y"});
  }
});

test("an identical peer write advances the baseline even when configure rejects our save",()=>{
  const saving=run(loaded,edit({theme:"dark"}),{type:"send"});
  const rejected=run(saving,{type:"received",preferences:sent(saving)},{type:"failed",error:"stale"});
  expect(rejected.draft!.value.theme).toBe("dark");
  const next=run(rejected,edit({textSize:17}),{type:"send"});
  if (next.status.kind!=="saving") throw new Error("expected next save");
  expect(next.status.baseline.theme).toBe("dark");
});

test("leaving waits for the write and pauses every send until the discard decision",()=>{
  const saving=run(loaded,edit({theme:"dark"}),{type:"send"});
  const leaving=autosave(saving,{type:"leave"});
  const failure={type:"failed",error:"offline"} as const;
  expect(autosave(leaving,failure).exit).toBeUndefined();
  const blocked=run(leaving,edit({textSize:17}),failure,{type:"send"});
  expect(blocked.exit).toBe("blocked");
  expect(blocked.status.kind).toBe("failed");
  expect(run(blocked,{type:"discard"},{type:"send"}).status.kind).toBe("idle");
  expect(sent(run(autosave(blocked,{type:"stay"}),{type:"send"})).textSize).toBe(17);
});

test("zero search weights use the durable defaults before an early echo and preserve subsequent edits",()=>{
  const weights=defaultPreferences.searchWeights;
  const zero={...weights};
  for (const key of Object.keys(zero) as (keyof typeof zero)[]) zero[key]=0;
  const initial=autosave(loaded,{type:"received",preferences:{...defaultPreferences,customRanking:true,searchWeights:{...weights,title:3}}});
  const saving=run(initial,edit({searchWeights:zero}),{type:"send"});
  expect(sent(saving).searchWeights).toEqual(weights);
  const echo={type:"received",preferences:sent(saving)} as const;
  expect(run(saving,echo,{type:"saved"}).status.kind).toBe("idle");
  const next=run(saving,edit({searchWeights:{...weights,title:7}}),echo,{type:"saved"},{type:"send"});
  expect(sent(next).searchWeights.title).toBe(7);
});

test("an older acknowledgement cannot undo a peer save matching a later edit",()=>{
  const saving=run(loaded,edit({theme:"dark"}),{type:"send"});
  const peer={...defaultPreferences,theme:"light" as const};
  const done=run(saving,edit({theme:"light"}),{type:"received",preferences:peer},{type:"saved"});
  expect(done.status.kind).toBe("idle");
  expect(done.draft!.base).toEqual(peer);
});

test("whitespace-only required fields hold the whole draft until corrected",()=>{
  for (const key of ["summaryPrompt","language"] as const) {
    const blocked=run(loaded,edit({[key]:" 　\n",theme:"dark"}),{type:"send"});
    expect(blocked.status).toMatchObject({kind:"pending",invalid:expect.any(String)});
    expect(sent(run(blocked,edit({[key]:"日本語"}),{type:"send"})).theme).toBe("dark");
  }
});

test("a new operation cancels pending navigation even if the previous save succeeds",()=>{
  const saving=run(loaded,edit({theme:"dark"}),{type:"send"});
  const waiting=autosave(saving,{type:"leave"});
  expect(autosave(autosave(waiting,{type:"stay"}),{type:"saved"}).exit).toBeUndefined();
});
