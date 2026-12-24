import { afterEach, expect, mock, test } from "bun:test";
import { renderToStaticMarkup } from "react-dom/server";
import type { RecordingJob } from "../src/contract/media";
import { StartRecording } from "../src/ui/StartRecording";
import { setLanguage } from "../src/ui/language";

afterEach(()=>setLanguage("ja"));

const job:RecordingJob={meeting:"recording-meeting",recording:"recording",phase:"recording"};
const props={meeting:job.meeting,disabled:false,start:()=>{},stop:(_recording:string)=>{},open:(_meeting:string)=>{}};

test("idle recording action preserves its start callback, shortcut and disabled state",()=>{
  const start=mock(()=>{});
  const button=StartRecording({...props,start,disabled:true})!;
  expect(renderToStaticMarkup(button)).toContain("録音を開始");
  expect(button.props.disabled).toBe(true);
  expect(button.props["aria-keyshortcuts"]).toBe("Meta+Shift+R");
  button.props.onClick();
  expect(start).toHaveBeenCalledTimes(1);
});

test("active meeting stops the recording even when starting is disabled",()=>{
  const stop=mock((_recording:string)=>{});
  const button=StartRecording({...props,job,disabled:true,stop})!;
  expect(renderToStaticMarkup(button)).toContain("録音を停止");
  expect(button.props.className).toContain("record stop");
  expect(button.props.disabled).toBe(false);
  button.props.onClick();
  expect(stop).toHaveBeenCalledWith(job.recording);
});

test.each(["starting","stopping"] as const)("%s cannot stop the recording",phase=>{
  const button=StartRecording({...props,job:{...job,phase}})!;
  expect(button.props.disabled).toBe(true);
  expect(renderToStaticMarkup(button)).toContain(phase==="starting" ? "録音準備中" : "保存中");
});

test("another meeting opens the active meeting instead of starting or stopping",()=>{
  const open=mock((_meeting:string)=>{});
  for (const phase of ["starting","recording","stopping"] as const) {
    const button=StartRecording({...props,meeting:"other-meeting",job:{...job,phase},disabled:true,open})!;
    expect(renderToStaticMarkup(button)).toContain(phase === "recording" ? "別のミーティングで録音中" : "録音先のミーティングを開く");
    expect(button.props.disabled).toBeUndefined();
    button.props.onClick();
  }
  expect(open.mock.calls).toEqual([[job.meeting],[job.meeting],[job.meeting]]);
});

test("transcription leaves recording actions hidden in either meeting",()=>{
  for (const meeting of [job.meeting,"other-meeting"]) {
    expect(StartRecording({...props,meeting,job:{...job,phase:"transcribing"}})).toBeNull();
  }
});

test("recording actions use English labels when selected",()=>{
  setLanguage("en");
  expect(renderToStaticMarkup(StartRecording(props))).toContain("Start recording");
  expect(renderToStaticMarkup(StartRecording({...props,job}))).toContain("Stop recording");
  expect(renderToStaticMarkup(StartRecording({...props,job,meeting:"other-meeting"}))).toContain("Recording in another meeting");
  for (const phase of ["starting","stopping"] as const) {
    const markup=renderToStaticMarkup(StartRecording({...props,job:{...job,phase},meeting:"other-meeting"}));
    expect(markup).toContain("Go to recording meeting");
    expect(markup).not.toContain("Recording in another meeting");
  }
});
