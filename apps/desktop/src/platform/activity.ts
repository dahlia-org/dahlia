import { sampleHelper } from "./sampling";
import type { AudioUsage } from "../contract/diagnostics";

export type Snapshot = { active: string[]; eligible: string[] } | null;

export function observeInput(helper:string, stop:boolean, signal:AbortSignal, receive:(sample:Snapshot)=>void) {
  return sampleHelper([helper,"activity",stop ? "stop" : "notify"],1000,signal,receive);
}

export function observeAudioUsage(helper:string, signal:AbortSignal, receive:(sample:AudioUsage | null)=>void) {
  return sampleHelper([helper,"audio-usage"],1000,signal,receive);
}
