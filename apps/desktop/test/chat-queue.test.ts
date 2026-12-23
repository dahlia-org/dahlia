import { expect, test } from "bun:test";
import { defaultPreferences, validatePreferences } from "../src/contract/preferences";
import { canPromote, canSteer, discard, editWaiting, enqueue, followUpMode, promote, type ChatQueue, type WaitingQuestion } from "../src/contract/chat-queue";

const expected={provider:"test",model:"fixture"};
function waiting(id:string,freshSession?:true):WaitingQuestion {
  return {id,request:{id:"",scope:"personal",thread:"personal",prompt:id,expected,freshSession}};
}

test("queue is the default, Command reverses the mode only when the current turn accepts instructions",()=>{
  expect(defaultPreferences.followUp).toBe("queue");
  expect(()=>validatePreferences({...defaultPreferences,followUp:"other" as "steer"})).toThrow("方式");
  for (const mode of ["queue","steer"] as const) {
    expect(followUpMode(mode,false,true)).toBe(mode);
    expect(followUpMode(mode,true,true)).not.toBe(mode);
    expect(followUpMode(mode,true,false)).toBe("queue");
    expect(followUpMode(mode,false,false)).toBe("queue");
  }
  const {request}=waiting("normal");
  expect(canSteer(request)).toBe(true);
  for (const change of [{freshSession:true as const},{prompt:"  /skill:foo"},{searchMeetings:true},{external:{host:"abc",service:"demo"}}]) {
    expect(canSteer({...request,...change})).toBe(false);
  }
});

test("send now cannot move a session boundary or move anything through it",()=>{
  const compact={items:[waiting("one"),waiting("/compact 議題"),waiting("two")]};
  expect(promote(compact,1,"attempt")).toBe(compact);
  expect(promote(compact,2,"attempt")).toBe(compact);
  const queue={items:[waiting("one"),waiting("two"),waiting("reset",true),waiting("four")]};
  expect(promote(queue,1,"attempt").items.map(item=>item.id)).toEqual(["two","one","reset","four"]);
  expect(promote(queue,2,"attempt")).toBe(queue);
  expect(promote(queue,3,"attempt")).toBe(queue);
  expect(enqueue(queue,waiting("end"),"attempt").steerAttempt).toBeUndefined();
  const first={items:queue.items.slice(2)};
  expect(promote(first,0,"attempt").steerAttempt).toBeUndefined();
  expect(promote(first,1,"attempt")).toBe(first);
  for (const status of [{editing:{id:"two",token:"edit",prompt:"two"}},{sending:"one"},{error:"not saved"}]) expect(canPromote({...queue,...status},1)).toBe(false);
});

test("editing and retrying retain the reset, only skipping an unsaved reset transfers it",()=>{
  const queued:ChatQueue={items:[waiting("one",true),waiting("two")],editing:{id:"one",token:"edit",prompt:"one"},error:"model"};
  const edited=editWaiting(queued,"one",{prompt:"new"});
  expect(edited.items[0].request).toMatchObject({expected,prompt:"new",freshSession:true});
  expect(edited.editing).toBeUndefined();
  expect(edited.error).toBe("model");
  const held=enqueue(edited,waiting("three"),"attempt");
  expect(held.steerAttempt).toBeUndefined();
  expect(held.items.map(item=>item.id)).toEqual(["one","two","three"]);
  expect(discard(held,"one").items[0].request.freshSession).toBeUndefined();
  expect(discard(held,"one",true).items[0].request.freshSession).toBe(true);
  expect(discard(held,"one",true).error).toBeUndefined();
  expect(discard({...held,sending:"one"},"one").items).toHaveLength(3);
  expect(enqueue({...held,paused:true},waiting("resume")).paused).toBe(false);
});
