import {dlopen, JSCallback} from "bun:ffi";
import {resolve} from "node:path";
import type {UpdateStatus} from "../contract/updates";

const statuses: UpdateStatus[] = ["idle", "available", "ready", "restarting", "unavailable"];

export async function sparkle(channel: string, changed: (status: UpdateStatus) => void) {
  const path = resolve("../Frameworks/libDahliaUpdates.dylib");
  if (!(channel === "stable" || channel === "canary") || !await Bun.file(path).exists()) return;
  const bridge = dlopen(path, {
    dahlia_updates_start: {args:["function"], returns:"void"},
    dahlia_updates_check: {args:[], returns:"void"},
    dahlia_updates_restart: {args:[], returns:"void"},
  });
  const callback = new JSCallback((index: number) => changed(statuses[index] ?? "unavailable"),
    {args:["i32"], returns:"void", threadsafe:true});
  bridge.symbols.dahlia_updates_start(callback.ptr);
  return {callback, check:bridge.symbols.dahlia_updates_check, restart:bridge.symbols.dahlia_updates_restart};
}
