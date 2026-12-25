import type { CaptionLanguages, CaptionLanguageStatus, CaptureTarget, CaptureWindow, Crop, InputVolumeChange, Microphone, PermissionStatus, RequestablePermission, Utterance } from "../contract/media";
import { validLine } from "../contract/media";
import { captionProcessSnapshot } from "./floating-captions";
import { sampleHelper } from "./sampling";
import { screenshotEncoding, type ScreenshotPreferences } from "../contract/recording-preferences";
import type { ImageEncoding } from "../contract/screenshot-format";
import type { LanguageDetection, SpeechCatalog } from "../contract/recognition";
import { captureAudio, type CaptureEvents, type CaptureSettings } from "./audio-capture";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";

type Sample = {excluded?:number[];created?:number;image?:string;crop?:Crop;cropped?:string};
type Frame = {created:number;image:Uint8Array;edit?:{crop:Crop;image:Uint8Array}};
export class SpeechStalled extends Error {}

export class Media {
  constructor(private helper: string) {}

  microphones():Promise<Microphone[]> { return this.inspect("microphones"); }
  speechLocales():Promise<SpeechCatalog> { return this.inspect("speech-locales"); }
  captionLanguages(languages:CaptionLanguages):Promise<CaptionLanguageStatus> {
    return this.inspect("caption-languages", JSON.stringify(languages));
  }
  async setInputVolume(change:InputVolumeChange) {
    const child = Bun.spawn([this.helper, "set-input-volume"], {
      stdin: new Blob([JSON.stringify(change)]), stdout: "ignore", stderr: "ignore", signal: AbortSignal.timeout(5000),
    });
    if (await child.exited !== 0) throw new Error("入力音量を変更できませんでした。");
  }
  permissions(request?: RequestablePermission): Promise<PermissionStatus> {
    return this.inspect("permissions", request);
  }

  captureWindows():Promise<CaptureWindow[]> { return this.inspect("windows"); }

  private async inspect(command:"microphones"|"permissions"|"windows"|"caption-languages"|"speech-locales", request?: string) {
    const args = request ? [this.helper, command, request] : [this.helper, command];
    const prompt = command === "permissions" && request;
    const child = Bun.spawn(args, {stdout:"pipe", stderr:"ignore", signal:AbortSignal.timeout(prompt ? 240_000 : 5000)});
    const [code,text] = await Promise.all([child.exited,new Response(child.stdout).text()]);
    if (code) throw new Error("Mac の状態を確認できませんでした。");
    return JSON.parse(text);
  }

  record(cwd:string,settings:CaptureSettings,events:CaptureEvents) {
    return captureAudio(this.helper,cwd,settings,events);
  }

  async play(cwd:string, offset:number, signal:AbortSignal) {
    const child = Bun.spawn([this.helper,"play",String(offset)],{cwd,signal,stdout:"ignore",stderr:"pipe"});
    const [code,error] = await Promise.all([child.exited,new Response(child.stderr).text()]);
    if (code) throw new Error(error.trim() || "再生できません。");
  }

  async transcribe(cwd: string, signal: AbortSignal, locale = "ja-JP", stallMinutes = 1,
    detection: LanguageDetection = "off", onFallback?: (count: number) => void) {
    const command = [this.helper, "transcribe", locale, String(stallMinutes)];
    if (detection !== "off") command.push(JSON.stringify({
      modelDirectory: join(cwd, "..", "Models", "WhisperKit"), candidates: detection === "all" ? undefined : detection,
    }));
    const child = Bun.spawn(command, { cwd, signal, stderr: "pipe", stdout: "pipe" });
    const [code, output, errors] = await Promise.all([child.exited, new Response(child.stdout).text(), new Response(child.stderr).text()]);
    if (code === 2) throw new SpeechStalled(`音声解析が${stallMinutes}分間進まなかったため、文字起こしを停止しました。`);
    if (code) throw new Error(errors.trim() || "文字起こしに失敗しました。");
    const {lines, fallbackCount}: {lines: Utterance[]; fallbackCount: number} = JSON.parse(output);
    if (!Array.isArray(lines) || !lines.length || !lines.every(validLine) || !Number.isSafeInteger(fallbackCount) || fallbackCount < 0) {
      throw new Error("発話または時刻を読み取れません。");
    }
    if (fallbackCount) onFallback?.(fallbackCount);
    return lines;
  }

  private async processImage(image:Uint8Array,mode:string[],signal:AbortSignal) {
    const child = Bun.spawn([this.helper,"screenshot",...mode],{stdin:image,stdout:"pipe",stderr:"pipe",signal});
    const [code,output,error] = await Promise.all([child.exited,new Response(child.stdout).text(),new Response(child.stderr).text()]);
    if (code) throw new Error(error.trim() || "画像を処理できませんでした。");
    return JSON.parse(output) as {text?:string;image?:string};
  }

  async preview(image:Uint8Array,signal:AbortSignal) {
    const result = await this.processImage(image,["preview"],AbortSignal.any([signal,AbortSignal.timeout(10000)]));
    if (!result.image) throw new Error("画像を縮小できません。");
    return result.image;
  }

  async png(image:Uint8Array) {
    const result = await this.processImage(image,["png"],AbortSignal.timeout(10000));
    if (!result.image) throw new Error("画像を変換できません。");
    return Buffer.from(result.image,"base64");
  }

  async analyze(image:Uint8Array,edit:{crop:Crop;encoding:ImageEncoding}|null,signal:AbortSignal) {
    const mode = edit ? [JSON.stringify(edit.crop),JSON.stringify(edit.encoding)] : ["original"];
    const result = await this.processImage(image,mode,signal);
    if (typeof result.text!=="string" || !!result.image!==!!edit) throw new Error("画像の認識に失敗しました。");
    return {text:result.text,image:result.image ? Buffer.from(result.image,"base64") : null};
  }

  watch(settings:ScreenshotPreferences, target:CaptureTarget, signal:AbortSignal, receive:(frame:Frame)=>void) {
    const window = target === "display" ? undefined : {id:target.id,pid:target.pid};
    const options = { window, seconds:settings.screenshotInterval || 20,
      adaptive:settings.screenshotAdaptive, threshold:settings.screenshotChange, shared:settings.screenshotShared, crop:settings.screenshotCrop,
      encoding:screenshotEncoding(settings) };
    return sampleHelper<Sample>([this.helper,"watch-screen",JSON.stringify(options)],options.adaptive ? 500 : options.seconds*1000,signal,sample=>{
      if (target === "display" && captionProcessSnapshot().some((pid,index)=>sample.excluded?.[index] !== pid)) {
        throw new Error("字幕ウィンドウを撮影対象から除外できませんでした。");
      }
      if (!sample.image) return;
      if (!sample.created || !Number.isSafeInteger(sample.created) || !!sample.crop!==!!sample.cropped) throw new Error("画像を確認できません。");
      const edit = sample.crop && sample.cropped ? {crop:sample.crop,image:Buffer.from(sample.cropped,"base64")} : undefined;
      receive({image:Buffer.from(sample.image,"base64"),created:sample.created,edit});
    }, target === "display" ? captionProcessSnapshot : undefined);
  }

  async screenshot(signal: AbortSignal, encoding: ImageEncoding):Promise<{image:Uint8Array;created:number}> {
    const dir = await mkdtemp(join(tmpdir(), "dahlia-shot-"));
    try {
      signal.throwIfAborted();
      const path = join(dir, "capture.png");
      const child = Bun.spawn(["/usr/sbin/screencapture", "-i", "-x", "-t", "png", path], { stderr: "ignore", signal });
      const file = Bun.file(path);
      if (await child.exited || !file.size) {
        throw new Error("撮影をキャンセルしたか、画面収録が許可されていません。システム設定の「プライバシーとセキュリティ」を確認してください。");
      }
      const result = await this.processImage(await file.bytes(),["encode",JSON.stringify(encoding)],AbortSignal.any([signal,AbortSignal.timeout(24_000)]));
      if (!result.image) throw new Error("画像を保存できません。");
      return {image:Buffer.from(result.image,"base64"),created:file.lastModified};
    } finally {
      await rm(dir, { recursive: true, force: true });
    }
  }
}
