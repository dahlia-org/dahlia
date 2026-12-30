import type { FileOperation, FileOperations, FileResult } from "../contract/library";
import type { RequestClient } from "../contract/request";

export function fileOperations(start:(request:FileOperation & {requestId:string})=>Promise<void>) {
  const pending=new Map<string,(result:FileResult)=>void>();
  function run<K extends keyof FileOperations>(method:K,input:FileOperations[K]["params"]) {
    const requestId=crypto.randomUUID();
    return new Promise<FileOperations[K]["response"]>((resolve,reject)=>{
      pending.set(requestId,result=>{
        if ("error" in result) reject(new Error(result.error));
        else resolve(result.value as FileOperations[K]["response"]);
      });
      start({method,input,requestId} as FileOperation & {requestId:string}).catch(error=>{
        if (pending.delete(requestId)) reject(error);
      });
    });
  }
  const requests:RequestClient<FileOperations>={
    saveSummaryFile:input=>run("saveSummaryFile",input),
    saveExport:input=>run("saveExport",input),
    exportImage:input=>run("exportImage",input),
    exportCanvas:input=>run("exportCanvas",input),
  };
  return {requests,finish(result:FileResult) {
    pending.get(result.requestId)?.(result);
    pending.delete(result.requestId);
  }};
}
