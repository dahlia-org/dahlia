import { $ } from "bun";
import { join } from "node:path";
import { nativeHelper, searchHelper } from "./native";
import { bundleUpdates } from "./bundle-updates";
import { bundlePi } from "./bundle-pi";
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
await $`xcrun clang -dynamiclib -fobjc-arc -framework AppKit -framework UniformTypeIdentifiers src/platform/window-controls.m -o ${contents}/MacOS/libDahliaWindow.dylib`;
await $`cp ${nativeHelper} ${searchHelper} ${contents}/MacOS/`;
for (const name of ["ABSEIL-LICENSE", "AUTHORS", "LICENSE", "PATENTS"]) {
  await $`cp ${`Vendor/DahliaAEC3-${name}.txt`} ${contents}/Resources/`;
}
for (const name of ["LICENSE", "THIRD-PARTY-NOTICES"]) {
  await $`cp ${`Vendor/DahliaLindera-${name}.txt`} ${contents}/Resources/`;
}
await bundlePi(join(contents,"Resources/pi"));
const definitions = "pi/pi-hermes-skills/hermes";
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
