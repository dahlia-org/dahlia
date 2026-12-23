import assert from "node:assert/strict";
import { nativeHelper } from "../native";
import { defaultPreferences } from "../src/contract/preferences";
import { meetingNotice, type MeetingSignal } from "../src/main/meeting-notice-content";
import { shellLanguage } from "../src/main/shell-language";
import { nativeMeetingNotice } from "../src/platform/meeting-notice";

const inspect = `
import AppKit
let target = Int(CommandLine.arguments[1])!
let all = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String:Any]] ?? []
let windows = all.filter { $0[kCGWindowOwnerPID as String] as? Int == target }
guard let window = windows.first(where: { $0[kCGWindowLayer as String] as? Int == NSWindow.Level.floating.rawValue }),
      let frame = window[kCGWindowBounds as String] as? [String:Double], let top = NSScreen.screens.first?.frame.maxY else { exit(1) }
let right = frame["X"]! + frame["Width"]!
let bottom = top - frame["Y"]! - frame["Height"]!
let aligned = NSScreen.screens.contains { abs($0.visibleFrame.maxX-right-18)<2 && abs(bottom-$0.visibleFrame.minY-18)<2 }
let focused = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid_t(target)
let state = [frame["Width"]!, frame["Height"]!, focused ? 1.0 : 0.0, aligned ? 1.0 : 0.0]
FileHandle.standardOutput.write(try JSONEncoder().encode(state))`;

const start = Date.now()+30_000;
const event:MeetingSignal = {kind:"calendar",key:"fixture",start,end:start+3600_000,title:"Design review · ".repeat(20),
  host:"meet.example.com",current:()=>true,refresh:async()=>{throw new Error("Unexpected calendar call");}};
const call:MeetingSignal = {kind:"call",key:"call"};
const compact = meetingNotice(call,defaultPreferences,false,shellLanguage("ja")).notice;
const large = meetingNotice(event,{...defaultPreferences,theme:"dark",textSize:18,liveCanvas:true,screenshotWindow:true},false,shellLanguage("en")).notice;

for (const notice of [compact,large]) {
  const child = Bun.spawn([nativeHelper,"meeting-notice"],{stdin:"pipe",stdout:"pipe",stderr:"inherit"});
  const timeout = setTimeout(()=>child.kill(),20_000);
  try {
    child.stdin.write(JSON.stringify(notice)+"\n");
    await child.stdin.flush();
    assert.equal(new TextDecoder().decode((await child.stdout.getReader().read()).value),"ready\n");
    const probe = Bun.spawn(["/usr/bin/swift","-e",inspect,String(child.pid)],{stdout:"pipe",stderr:"inherit"});
    const output = await new Response(probe.stdout).text();
    assert.equal(await probe.exited,0,"No visible floating meeting notice");
    const [width,height,focused,aligned] = JSON.parse(output);
    assert.equal(focused,0,"Notice stole focus");
    assert.equal(aligned,1,"Notice is not in a visible bottom corner");
    assert.equal(width,notice===large ? 416 : 370);
    assert.ok(height>130 && height<440,`Unexpected height: ${height}`);
    console.log(`PASS: ${notice.kind} notice · ${width} × ${height} pt · floating bottom right without activation`);
  } finally {
    await child.stdin.end();
    const status = await child.exited;
    clearTimeout(timeout);
    assert.equal(status,0,"Notification did not close on parent disconnect");
  }
}

const control = new AbortController();
const pending = nativeMeetingNotice(nativeHelper)(compact,control.signal);
setTimeout(()=>control.abort(),600);
await assert.rejects(pending);
console.log("PASS: parent disconnect and cancellation close the native notice without an action");
