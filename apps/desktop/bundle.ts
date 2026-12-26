import { $ } from "bun";
import { join } from "node:path";
import { nativeHelper, searchHelper } from "./native";
import { bundleUpdates } from "./bundle-updates";
import { gatewayFiles, managedFiles } from "./src/platform/pi-resources";
import { bundleCli } from "./bundle-cli";

const dir = process.env.ELECTROBUN_BUILD_DIR!;
const [app] = new Bun.Glob("*.app").scanSync({ cwd: dir, onlyFiles: false });
if (!app) throw new Error("Missing app bundle");
const contents = join(dir, app, "Contents");
await bundleCli(contents,process.env.DAHLIA_DEV_SESSION ? Bun.CryptoHasher.hash("sha256",import.meta.dir,"hex").slice(0,16) : undefined);
const compiler=await Bun.build({entrypoints:["src/platform/canvas-worker.ts"],target:"bun",minify:true,
  outdir:join(contents,"Resources/app/bun")});
if (!compiler.success) throw new AggregateError(compiler.logs,"Cannot build the Canvas validator");
await bundleUpdates(contents);
await $`xcrun clang -dynamiclib -fobjc-arc -framework AppKit src/platform/window-controls.m -o ${contents}/MacOS/libDahliaWindow.dylib`;
await $`cp ${nativeHelper} ${searchHelper} ${contents}/MacOS/`;
for (const name of ["ABSEIL-LICENSE", "AUTHORS", "LICENSE", "PATENTS"]) {
  await $`cp ${`../../Vendor/DahliaAEC3-${name}.txt`} ${contents}/Resources/`;
}
for (const name of ["LICENSE", "THIRD-PARTY-NOTICES"]) {
  await $`cp ${`../../Vendor/DahliaLindera-${name}.txt`} ${contents}/Resources/`;
}
await $`mkdir -p ${contents}/Resources/pi`;
const storage=await Bun.build({entrypoints:["src/platform/volume-storage.ts"],target:"bun",outdir:join(contents,"Resources/pi")});
if (!storage.success) throw new AggregateError(storage.logs,"Cannot build the storage adapter");
const shared = "../../packages/pi-shared";
await $`cp -R ${join(shared,"pi-auto-review")} ${contents}/Resources/pi/`;
const gateway = gatewayFiles.map(name => join(shared, name));
const managed = managedFiles.map(name => join("pi", name));
await $`cp pi/package.json pi/bun.lock pi/web-access.sb src/contract/gateway.ts src/contract/mcp-chat.ts ${gateway} ${managed} ${contents}/Resources/pi/`;
await $`cp ${shared}/pi-mcp-events/events.ts ${contents}/Resources/pi/mcp-events.ts`;
await $`cp ${shared}/pi-mcp-elicitation/elicitation.ts ${contents}/Resources/pi/mcp-elicitation.ts`;
const definitions = join(shared, "pi-hermes-skills/hermes");
const hermes = join(contents, "Resources/app/bun/hermes");
await $`mkdir -p ${hermes}`;
await $`cp ${definitions}/threat-patterns.json ${definitions}/LICENSE ${hermes}/`;
await $`cp src/platform/dahlia-mcp.ts ${contents}/Resources/`;
for (const [key, value] of Object.entries({
  NSMicrophoneUsageDescription: "ミーティングであなたの声を録音します。",
  NSCalendarsFullAccessUsageDescription: "予定の表示・通知、会議との関連付けに使います。チャットで依頼した予定の変更は、内容を確認して許可したときだけ保存します。",
  NSAudioCaptureUsageDescription: "ミーティングでMacの音声を録音します。",
  NSSpeechRecognitionUsageDescription: "保存した音声をMacで文字起こしします。",
})) {
  await $`plutil -replace ${key} -string ${value} ${contents}/Info.plist`;
}
