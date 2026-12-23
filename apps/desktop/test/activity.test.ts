import { expect, test } from "bun:test";
import { activityMode, ActivityTracker } from "../src/main/activity";

const idle = {active:[],eligible:[]};
const call = {active:["Zoom"],eligible:["Zoom"]};
const browser = {active:["Chrome"],eligible:[]};

test("meeting alerts gate only idle monitoring, never automatic stop",()=>{
  const paused = {meetingDetection:false,notifyCall:true,autoStop:true};
  const recording = {phase:"recording",recording:"capture"} as const;
  expect(activityMode(undefined,paused)).toBeUndefined();
  expect(activityMode(recording,paused)).toBe("capture");
  expect(activityMode(recording,{...paused,autoStop:false,meetingDetection:true})).toBeUndefined();
  expect(activityMode({...recording,phase:"stopping"},paused)).toBeUndefined();
  expect(activityMode(undefined,{...paused,meetingDetection:true})).toBe("idle");
  expect(activityMode(undefined,{...paused,meetingDetection:true,notifyCall:false})).toBeUndefined();
});

test("baseline is silent and simultaneous arrivals trigger only one notification",()=>{
  const tracker = new ActivityTracker();
  expect(tracker.sample(call,0)).toBeUndefined();
  expect(tracker.sample(idle,1000)).toBeUndefined();
  expect(tracker.sample({active:["Chrome","Zoom"],eligible:["Zoom"]},2000)).toBe("notify");
  expect(tracker.sample(call,3000)).toBeUndefined();
});

test("call must qualify, all inputs leave and failed samples reset the grace interval",()=>{
  const tracker = new ActivityTracker();
  for (let second=0;second<=30;second++) expect(tracker.sample(call,second*1000)).toBeUndefined();
  for (let second=31;second<=36;second++) expect(tracker.sample(browser,second*1000)).not.toBe("stop");
  for (let second=37;second<=46;second++) {
    expect(tracker.sample(second===41 ? null : idle,second*1000)).toBe(second===46 ? "stop" : undefined);
  }
});

test("unconfirmed browser, interrupted eligibility and clock gaps never qualify",()=>{
  const tracker = new ActivityTracker();
  for (let second=0;second<90;second++) {
    const sample = second>=80 ? idle : second%29===0 ? browser : {...browser,eligible:browser.active};
    expect(tracker.sample(sample,second*1000)).not.toBe("stop");
  }
  tracker.sample(call,100_000);
  tracker.sample(call,150_000);
  for (let second=151;second<160;second++) expect(tracker.sample(idle,second*1000)).not.toBe("stop");
});
