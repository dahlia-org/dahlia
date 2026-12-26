import { sampleHelper } from "./sampling";
import type { AudioUsage } from "../contract/diagnostics";

export type CallActivity = { active: string[]; eligible: string[] } | null;

export function observeCallActivity(helper:string, mode:"stop"|"notify", signal:AbortSignal, receive:(sample:CallActivity)=>void) {
  return sampleHelper([helper,"activity",mode],1000,signal,receive);
}

export function observeAudioUsage(helper:string, signal:AbortSignal, receive:(sample:AudioUsage | null)=>void) {
  return sampleHelper([helper,"audio-usage"],1000,signal,receive);
}
