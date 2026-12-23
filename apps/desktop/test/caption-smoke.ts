import assert from "node:assert/strict";
import { nativeHelper } from "../native";

const child = Bun.spawn([nativeHelper,"caption-overlay"],{stdin:"pipe",stdout:"pipe",stderr:"inherit"});
const timeout = setTimeout(()=>child.kill(),15_000);
const inspect = `
import AppKit
let target = Int(CommandLine.arguments[1])!
let all = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String:Any]] ?? []
let windows = all.filter { $0[kCGWindowOwnerPID as String] as? Int == target }
guard let window = windows.first(where: { $0[kCGWindowLayer as String] as? Int == NSWindow.Level.floating.rawValue }),
      let frame = window[kCGWindowBounds as String] as? [String:Double] else { exit(1) }
let state = [frame["Width"]!, frame["Height"]!, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid_t(target) ? 1.0 : 0.0]
FileHandle.standardOutput.write(try JSONEncoder().encode(state))`;

async function measure() {
  const probe = Bun.spawn(["/usr/bin/swift","-e",inspect,String(child.pid)],{stdout:"pipe",stderr:"inherit"});
  const output = await new Response(probe.stdout).text();
  assert.equal(await probe.exited,0,"Floating window not visible");
  const [width,height,focused] = JSON.parse(output);
  assert.equal(focused,0,"Caption overlay activated");
  assert.ok(width>300 && width<=720 && height>=40,`Invalid caption frame ${width} x ${height}`);
  return height as number;
}

async function show(lines:object) {
  child.stdin.write(JSON.stringify({language:"ja",textSize:14,...lines})+"\n");
  await child.stdin.flush();
}

try {
  await show({});
  assert.equal(new TextDecoder().decode((await child.stdout.getReader().read()).value),"ready\n");
  const idle = await measure();
  await show({mic:{text:"こんにちは",translation:"Hello"},system:{text:"発話の折り返しを確認します。".repeat(8)}});
  const spoken = await measure();
  assert.ok(spoken>idle,`Expected more room for captions: ${spoken} vs ${idle}`);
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
