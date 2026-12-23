import { expect, test } from "bun:test";
import type { PermissionStatus, RequestablePermission } from "../src/contract/media";
import { deviceRequests, microphoneRequests } from "../src/main/device-requests";

const unexpected = async () => { throw new Error("Unexpected device request"); };

test("caption checks accept only known languages without requesting microphone access", async () => {
  const calls:unknown[]=[];
  const devices = deviceRequests({permissions:unexpected,captionLanguages:async request=>{
    calls.push(request);
    return {speech:"installed",translation:request.target ? "missing" : undefined};
  }},()=>false);
  expect(await devices.captionLanguages({locale:"ja-JP",target:"en-US"})).toEqual({speech:"installed",translation:"missing"});
  expect(await devices.captionLanguages({locale:"ja-JP"})).toMatchObject({speech:"installed"});
  expect(()=>devices.captionLanguages({locale:"ja-JP",target:"unknown"})).toThrow();
  expect(()=>devices.captionLanguages({locale:""})).toThrow();
  expect(calls).toEqual([{locale:"ja-JP",target:"en-US"},{locale:"ja-JP",target:undefined}]);
});

test("checking access never prompts and only explicit microphone and calendar actions can request consent", async () => {
  const requests: (RequestablePermission | undefined)[] = [];
  const urls: string[] = [];
  const status: PermissionStatus = {microphone: "notDetermined", calendar: "restricted", screen: "granted", systemAudio: "denied"};
  const devices = deviceRequests({
    captionLanguages: unexpected,
    permissions: async request => { requests.push(request); return status; },
  }, url => { urls.push(url); return !url.endsWith("Calendars") && !url.endsWith("security"); });
  expect(await devices.permissions({})).toEqual(status);
  expect(requests).toEqual([undefined]);
  await devices.requestPermission({pane: "microphone"});
  await devices.requestPermission({pane: "calendar"});
  expect(() => devices.requestPermission({pane: "systemAudio" as RequestablePermission})).toThrow();
  expect(requests).toEqual([undefined, "microphone", "calendar"]);
  for (const pane of ["screen", "systemAudio", "microphone"] as const) await devices.openPrivacy({pane});
  expect(() => devices.openPrivacy({pane: "calendar"})).toThrow();
  expect(() => devices.openPrivacy({pane: "toString" as "screen"})).toThrow();
  expect(urls.map(url => new URL(url).search)).toEqual(["?Privacy_ScreenCapture", "?Privacy_AudioCapture", "?Privacy_Microphone", "?Privacy_Calendars", ""]);
});

test("sound and system audio links use their own panes, with fixed fallbacks", async () => {
  const urls:string[]=[];
  const open=(url:string)=>{ urls.push(url); return urls.length===2 || urls.length===5; };
  const controls=microphoneRequests({microphones:async()=>[],setInputVolume:async()=>{}},open);
  await controls.openSoundInput({});
  const privacy=deviceRequests({permissions:unexpected,captionLanguages:unexpected},open);
  await privacy.openPrivacy({pane:"systemAudio"});
  expect(urls).toEqual([
    "x-apple.systempreferences:com.apple.Sound-Settings.extension?input",
    "x-apple.systempreferences:com.apple.Sound-Settings.extension",
    "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AudioCapture",
    "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture",
    "x-apple.systempreferences:com.apple.preference.security",
  ]);
  expect(()=>controls.openSoundInput({})).toThrow();
});

test("input volume changes are bounded, serialized across windows and released after a failure", async () => {
  const writes:unknown[]=[];
  const first=Promise.withResolvers<void>();
  const controls=microphoneRequests({
    microphones:async()=>[],
    async setInputVolume(input) { writes.push(input); if (writes.length===1) await first.promise; },
  },()=>false);
  const change={id:"local", useDefault:true, expected:0.25, value:0.5};
  for (const patch of [{id:""},{id:"a\0b"},{id:"a".repeat(1025)},{expected:NaN},{expected:-1},{value:Infinity},{value:1.1},{useDefault:1}]) {
    await expect(controls.setInputVolume({...change,...patch} as typeof change)).rejects.toThrow();
  }
  expect(writes).toHaveLength(0);
  const writing=controls.setInputVolume(change);
  await expect(controls.setInputVolume(change)).rejects.toThrow();
  first.reject(new Error("stale"));
  await expect(writing).rejects.toThrow("stale");
  await controls.setInputVolume({...change,value:0});
  expect(writes).toEqual([change,{...change,value:0}]);
});
