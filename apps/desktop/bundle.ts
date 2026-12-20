import { $ } from "bun";
import { join } from "node:path";

const dir = process.env.ELECTROBUN_BUILD_DIR!;
const [app] = new Bun.Glob("*.app").scanSync({ cwd: dir, onlyFiles: false });
if (!app) throw new Error("Missing app bundle");
const contents = join(dir, app, "Contents");
await $`cp .build/debug/MeetingAudio ${contents}/MacOS/MeetingAudio`;
for (const [key, value] of Object.entries({
  NSMicrophoneUsageDescription: "ミーティングであなたの声を録音します。",
  NSAudioCaptureUsageDescription: "ミーティングでMacの音声を録音します。",
  NSSpeechRecognitionUsageDescription: "保存した音声をMacで文字起こしします。",
})) {
  await $`plutil -replace ${key} -string ${value} ${contents}/Info.plist`;
}
