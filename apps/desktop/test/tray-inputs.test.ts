import { expect, test } from "bun:test";
import type { RecordingJob } from "../src/contract/media";
import { shellLanguage } from "../src/main/shell-language";
import { TrayInputs } from "../src/main/tray-inputs";

function recording(source:RecordingJob["source"]):RecordingJob {
  return {phase:"recording",recording:crypto.randomUUID(),meeting:"test",source,inputs:{revision:crypto.randomUUID(),microphone:""}};
}

function action(menu:ReturnType<TrayInputs["menu"]>,label:string) {
  for (const item of menu!.submenu) {
    if (item.type==="normal" && item.label===label) return item;
  }
  throw new Error(`Missing menu item: ${label}`);
}

test("the recording tray guards the last input and ties its device actions to the rendered menu",async()=>{
  const changed=Promise.withResolvers<void>();
  const tray=new TrayInputs(async()=>[{name:"Headset",id:"private-uid"}],changed.resolve,shellLanguage("en").text);
  const job=recording("system");
  expect(tray.menu()).toBeUndefined();
  tray.menu(job);
  await changed.promise;
  const menu=tray.menu(job);
  expect(JSON.stringify(menu)).not.toContain("private-uid");
  expect(action(menu,"Mac audio")).toMatchObject({checked:true,enabled:false});
  expect(action(menu,"Microphone off")).toMatchObject({checked:true,enabled:false});
  const headset=action(menu,"Headset").action!;
  expect(tray.select(headset)).toEqual({source:"mic",enabled:true,microphone:"private-uid",recording:job.recording,expected:job.inputs!.revision});
  job.inputs!.pending="mic";
  expect(action(tray.menu(job),"Headset").enabled).toBeFalse();
  expect(tray.select(headset)).toBeUndefined();
  job.inputs={revision:crypto.randomUUID(),microphone:"private-uid"};
  job.source="both";
  const next=tray.menu(job);
  expect(action(next,"Headset")).toMatchObject({checked:true,enabled:false});
  expect(tray.select(action(next,"Microphone off").action!)).toMatchObject({source:"mic",enabled:false});
  const toggle=action(next,"Mac audio").action!;
  expect(tray.select(toggle)).toMatchObject({source:"system",enabled:false});
  tray.menu();
  expect(tray.select(toggle)).toBeUndefined();
});

test("discard a microphone list from a previous recording and support manual refresh after failure",async()=>{
  const old=Promise.withResolvers<{name:string;id:string}[]>();
  let calls=0,refreshes=0;
  const tray=new TrayInputs(async()=>{
    if (++calls===1) return old.promise;
    if (calls===2) throw new Error("Unavailable");
    return [{name:"New",id:"2"}];
  },()=>refreshes++,shellLanguage("ja").text);
  tray.menu(recording("both"));
  const job=recording("mic");
  tray.menu(job);
  await Bun.sleep(0);
  const menu=tray.menu(job);
  expect(action(menu,"マイクをオフ").enabled).toBeFalse();
  expect(tray.select(action(menu,"Mac の音声").action!)).toMatchObject({source:"system",enabled:true});
  tray.select(action(menu,"マイクの取得を再試行").action!);
  await Bun.sleep(0);
  old.resolve([{name:"Old",id:"1"}]);
  await Bun.sleep(0);
  expect(refreshes).toBe(2);
  expect(action(tray.menu(job),"New").enabled).toBeTrue();
});

test("discovery never reports an unverified disconnect or refreshes a menu while constructing it",async()=>{
  let calls=0;
  const tray=new TrayInputs(()=>{throw new Error("unavailable");},()=>calls++,shellLanguage("ja").text);
  const job=recording("mic");
  job.inputs!.microphone="headset";
  expect(action(tray.menu(job),"選択中のマイク").checked).toBeTrue();
  expect(calls).toBe(0);
  await Bun.sleep(0);
  expect(calls).toBe(1);
  expect(action(tray.menu(job),"選択中のマイク").checked).toBeTrue();
});
