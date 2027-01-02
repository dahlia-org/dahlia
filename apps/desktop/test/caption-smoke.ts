import assert from "node:assert/strict";
import type { CaptionPreview } from "../src/platform/floating-captions";
import { nativeHelper } from "../native";

const child = Bun.spawn([nativeHelper,"caption-overlay"],{stdin:"pipe",stdout:"pipe",stderr:"inherit"});
const timeout = setTimeout(()=>child.kill(),15_000);
const inspect = `
import AppKit
let target = Int(CommandLine.arguments[1])!
let all = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String:Any]] ?? []
let windows = all.filter { $0[kCGWindowOwnerPID as String] as? Int == target }
guard let window = windows.first(where: { ($0[kCGWindowLayer as String] as? Int ?? 0) > NSWindow.Level.floating.rawValue }),
      let frame = window[kCGWindowBounds as String] as? [String:Double] else { exit(1) }
let state = [frame["Width"]!, frame["Height"]!, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid_t(target) ? 1.0 : 0.0]
FileHandle.standardOutput.write(try JSONEncoder().encode(state))`;

async function measure() {
  const probe = Bun.spawn(["/usr/bin/swift","-e",inspect,String(child.pid)],{stdout:"pipe",stderr:"inherit"});
  const output = await new Response(probe.stdout).text();
  assert.equal(await probe.exited,0,"Captions must appear above floating windows");
  const [width,height,focused] = JSON.parse(output);
  assert.equal(focused,0,"Caption overlay activated");
  assert.ok(width>300 && width<=960 && height>=40,`Invalid caption frame ${width} x ${height}`);
  return height as number;
}

async function show(lines:CaptionPreview, language="ja") {
  child.stdin.write(JSON.stringify({language,textSize:14,...lines})+"\n");
  await child.stdin.flush();
}

try {
  await show({});
  assert.equal(new TextDecoder().decode((await child.stdout.getReader().read()).value),"ready\n");
  const idle = await measure();
  const first = {text:"こんにちは",partial:false,translation:"Hello"};
  const system = [{text:"発話の折り返しを確認します。".repeat(8), partial:true}];
  await show({mic:[first,first,first],system});
  const history = await measure();
  const latest = {text:"次の発話",partial:true};
  await show({mic:[first,first,first,latest],system});
  const interim = await measure();
  assert.ok(interim>history,"Fourth interim utterance is missing");
  await show({mic:[first,first,first,{...latest,translation:"Next sentence"}],system});
  const spoken = await measure();
  assert.ok(spoken>interim && history>idle,`Expected more room for captions: ${spoken} vs ${idle}`);
  const failed = {...latest,translationFailed:true};
  await show({mic:[latest,latest],system:[latest]},"en");
  const plain = await measure();
  await show({mic:[failed,latest],system:[latest]},"en");
  const warning = await measure();
  assert.ok(warning>plain,"Missing translation status");
  await show({mic:[failed,failed],system:[failed]},"en");
  assert.equal(await measure(),warning,"Repeated translation status");
  await show({});
  assert.equal(await measure(),idle);
  console.log(`PASS: nonactivating floating panel → two sources and translation (${idle} → ${spoken} pt) → idle`);
} finally {
  await child.stdin.end();
  const status = await child.exited;
  clearTimeout(timeout);
  assert.equal(status,0);
  console.log("PASS: caption overlay closed on parent disconnect");
}
