import { expect, test } from "bun:test";
import { GenerationSlots } from "../src/main/generation-slots";

function occupied() {
  const slots=new GenerationSlots();
  const signal=new AbortController().signal;
  const gate=Promise.withResolvers<void>();
  const active=Array.from({length:3},()=>slots.run(signal,{
    onWaiting:()=>{throw new Error("unexpected wait");},
  },()=>gate.promise));
  return {slots,signal,release:()=>{gate.resolve(); return Promise.all(active);}};
}

test("generation slots serve manual work in order, with bounded overtaking of automatic work",async()=>{
  const {slots,signal,release}=occupied();
  const order:string[]=[];
  const queued=["auto1","auto2","chat1","chat2","chat3","chat4","chat5"].map(name=>
    slots.run(signal,{background:name.startsWith("auto")},async()=>order.push(name)));
  expect(order).toEqual([]);
  await release();
  await Promise.all(queued);
  expect(order).toEqual(["chat1","chat2","chat3","auto1","chat4","chat5","auto2"]);
});

test("generation slots cap the queue, reuse cancelled positions and never start an aborted request",async()=>{
  const {slots,signal,release}=occupied();
  const cancel=new AbortController();
  const waiting:boolean[]=[];
  const skipped=slots.run(cancel.signal,{onWaiting:value=>waiting.push(value)},async()=>"sent");
  const queued=Array.from({length:11},()=>slots.run(signal,{},async()=>"ok"));
  await expect(slots.run(signal,{},async()=>"sent")).rejects.toThrow("いっぱい");
  expect(waiting).toEqual([true]);
  cancel.abort(new Error("cancelled"));
  await expect(skipped).rejects.toThrow("cancelled");
  expect(waiting).toEqual([true,false]);
  queued.push(slots.run(signal,{},async()=>"ok"));
  await release();
  expect(await Promise.all(queued)).toEqual(Array(12).fill("ok"));
});

test("cancellation on registration or admission, notification errors and failed starts do not leak slots",async()=>{
  const {slots,signal,release}=occupied();
  const sent:string[]=[];
  const start=async()=>sent.push("sent");
  const early=new AbortController();
  await expect(slots.run(early.signal,{onWaiting:()=>early.abort(new Error("early"))},start)).rejects.toThrow("early");
  const late=new AbortController();
  const skipped=slots.run(late.signal,{onWaiting:value=>{if (!value) late.abort(new Error("late"));}},start);
  const broken=slots.run(signal,{onWaiting:value=>{if (!value) throw new Error("broken");}},start);
  const failed=slots.run(signal,{},async()=>{throw new Error("failed");});
  const results=Promise.allSettled([skipped,broken,failed]);
  const next=Array.from({length:3},()=>slots.run(signal,{},start));
  await release();
  expect((await results).map(result=>result.status==="rejected" && result.reason.message)).toEqual(["late","broken","failed"]);
  await Promise.all(next);
  expect(sent).toHaveLength(3);
  await Promise.all(Array.from({length:3},()=>slots.run(signal,{onWaiting:()=>{throw new Error("leaked");}},start)));
});
