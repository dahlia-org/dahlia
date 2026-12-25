import type { storageBytes } from "../platform/storage-usage";

export function storageUsage(measure:()=>ReturnType<typeof storageBytes>) {
  let snapshot:ReturnType<typeof measure>|undefined;
  return ()=>snapshot ??= measure().catch(reason=>{snapshot=undefined;throw reason;});
}
