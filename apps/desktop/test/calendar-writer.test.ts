import { expect, test } from "bun:test";
import { chmodSync } from "node:fs";
import { join } from "node:path";
import { appleCalendarWriter, CalendarChangedError, type AppleMutation } from "../src/platform/calendar-writer";
import { LibraryFixture } from "./fixtures/library";

const request:AppleMutation={action:"create",calendarID:"work",fields:{title:"Meeting",start:1,end:2,description:"日本語\ncommit\n"}};

async function setup({root}:LibraryFixture) {
  const helper=join(root,"calendar-helper.ts");
  await Bun.write(helper,Bun.file(join(import.meta.dir,"fixtures/calendar-helper.ts")));
  chmodSync(helper,0o755);
  return {writer:appleCalendarWriter(helper),saved:()=>Bun.file(join(root,"committed"))};
}

test("native calendar handshake requires a separate confirmation after the matching revision",async()=>{
  using fixture=new LibraryFixture();
  const {writer,saved}=await setup(fixture);
  const {signal}=new AbortController();
  const preview=await writer.prepare(request,signal);
  expect(preview.calendar.id).toBe(request.calendarID);
  expect(preview.revision).toBe("original");
  expect(await saved().exists()).toBeFalse();
  let checked=0;
  await writer.commit(request,preview.revision,signal,()=>checked++);
  expect(checked).toBe(1);
  expect(await saved().json()).toEqual(request);
});

for (const problem of ["stale","scope","cancelled","before start"] as const) {
  test(`native calendar handshake sends no commit when ${problem}`,async()=>{
    using fixture=new LibraryFixture();
    const {writer,saved}=await setup(fixture);
    const cancellation=new AbortController();
    if (problem==="before start") cancellation.abort();
    let checked=false;
    await expect(writer.commit(request,problem==="stale" ? "expired" : "original",cancellation.signal,()=>{
      checked=true;
      if (problem==="scope") throw new Error("Connection changed");
      if (problem==="cancelled") cancellation.abort();
    })).rejects.toThrow();
    expect(checked).toBe(problem==="scope" || problem==="cancelled");
    expect(await saved().exists()).toBeFalse();
  });
}

test("a missing saved acknowledgement is not a successful calendar change",async()=>{
  using fixture=new LibraryFixture();
  const {writer,saved}=await setup(fixture);
  const input={...request,calendarID:"unconfirmed"};
  await expect(writer.commit(input,"original",new AbortController().signal,()=>{})).rejects.toThrow("not confirmed");
  expect(await saved().json()).toEqual(input);
});

test("an occurrence lost during commit reports changed without saving",async()=>{
  using fixture=new LibraryFixture();
  const {writer,saved}=await setup(fixture);
  const reply:AppleMutation={action:"respond",calendarID:"changed",event:"one",eventStart:1,response:"tentative"};
  await expect(writer.commit(reply,"original",new AbortController().signal,()=>{}))
    .rejects.toBeInstanceOf(CalendarChangedError);
  expect(await saved().exists()).toBeFalse();
});
