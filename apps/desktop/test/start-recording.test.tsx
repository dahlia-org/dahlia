import { expect, mock, test } from "bun:test";
import type { HTMLButtonElement } from "happy-dom";
import type { RecordingJob } from "../src/contract/media";
import { solidDOM } from "./fixtures/solid-dom";

const mount=solidDOM();
const job:RecordingJob={meeting:"recording-meeting",recording:"recording",phase:"recording"};
function render(active?:RecordingJob,id=job.meeting,busy=false,language:"ja"|"en"="ja") {
  const start=mock(()=>{}),stop=mock(()=>{}),open=mock((_id:string)=>{});
  const body=mount(app=>app.mountRecordButton({id,job:active,busy,start,stop,open}),language);
  return {button:body.querySelector<HTMLButtonElement>("button"),start,stop,open};
}

test("idle recording action preserves its start callback, shortcut and disabled state",()=>{
  const {button,start}=render();
  expect(button!.textContent).toContain("録音を開始");
  expect(button!.getAttribute("aria-keyshortcuts")).toBe("Meta+Shift+R");
  button!.click();
  expect(start).toHaveBeenCalledTimes(1);
  expect(render(undefined,job.meeting,true).button!.disabled).toBe(true);
});

test("only a live recording can be stopped from its meeting",()=>{
  const {button,stop}=render(job);
  expect(button!.textContent).toContain("録音を停止");
  expect(button!.classList.contains("stop")).toBe(true);
  expect(button!.disabled).toBe(false);
  button!.click();
  expect(stop).toHaveBeenCalledTimes(1);
});

test.each(["starting","stopping"] as const)("%s cannot stop the recording",phase=>{
  const {button}=render({...job,phase});
  expect(button!.disabled).toBe(true);
  expect(button!.textContent).toContain(phase==="starting" ? "録音準備中" : "保存中");
});

test("another meeting opens the active meeting instead of starting or stopping",()=>{
  for (const phase of ["starting","recording","stopping"] as const) {
    const {button,open}=render({...job,phase},"other",true);
    expect(button!.textContent).toContain(phase==="recording" ? "別のミーティングで録音中" : "録音先のミーティングを開く");
    expect(button!.disabled).toBe(false);
    button!.click();
    expect(open).toHaveBeenCalledWith(job.meeting);
  }
});

test("transcription leaves recording actions hidden in either meeting",()=>{
  for (const id of [job.meeting,"other"]) expect(render({...job,phase:"transcribing"},id).button).toBeNull();
});

test("recording actions use English labels when selected",()=>{
  const label=(active?:RecordingJob,id=job.meeting)=>render(active,id,false,"en").button!.textContent;
  expect(label()).toContain("Start recording");
  expect(label(job)).toContain("Stop recording");
  expect(label(job,"other")).toContain("Recording in another meeting");
  for (const phase of ["starting","stopping"] as const) {
    expect(label({...job,phase},"other")).toContain("Go to recording meeting");
  }
});
